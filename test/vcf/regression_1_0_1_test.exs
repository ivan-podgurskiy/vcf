defmodule VCF.Regression101Test do
  use ExUnit.Case, async: true

  alias VCF.Error
  alias VCF.Field
  alias VCF.Metadata

  @columns "#CHROM\tPOS\tID\tREF\tALT\tQUAL\tFILTER\tINFO\n"
  @record "chr1\t10\t.\tA\tC\t.\t.\t.\n"

  defp vcf(version, metadata, records \\ @record) do
    "##fileformat=VCFv#{version}\n" <> metadata <> @columns <> records
  end

  defp temporary_directory do
    directory = Path.join(System.tmp_dir!(), "vcf-101-#{System.unique_integer([:positive])}")
    File.mkdir_p!(directory)
    on_exit(fn -> File.rm_rf!(directory) end)
    directory
  end

  describe "VCF 4.3+ identifiers" do
    test "accepts spec-valid contig, ALT, FILTER, and legacy 1000G INFO IDs" do
      metadata =
        "##contig=<ID=1,length=100>\n" <>
          "##contig=<ID=HLA-A*01:01:01:01>\n" <>
          "##ALT=<ID=DEL:ME,Description=\"Mobile element deletion\">\n" <>
          "##FILTER=<ID=10bp,Description=\"Near an indel\">\n" <>
          "##INFO=<ID=1000G,Number=0,Type=Flag,Description=\"In 1000 Genomes\">\n"

      records =
        "1\t10\t.\tA\t<DEL:ME>\t.\t10bp\t1000G\n" <>
          "HLA-A*01:01:01:01\t5\t.\tA\t<HLA-A>\t.\t.\t.\n" <>
          "<assembly>\t5\t.\tA\tC\t.\t.\t.\n"

      for version <- ~w(4.3 4.4 4.5) do
        assert {:ok, document} = VCF.parse(vcf(version, metadata, records))
        assert Enum.map(document.records, & &1.chrom) == ["1", "HLA-A*01:01:01:01", "<assembly>"]
      end
    end

    test "still rejects IDs outside each kind's grammar" do
      for {metadata, id} <- [
            {"##contig=<ID=*chr>\n", "*chr"},
            {"##ALT=<ID=\"DEL,ME\",Description=\"x\">\n", "DEL,ME"},
            {"##FILTER=<ID=0,Description=\"x\">\n", "0"},
            {"##FILTER=<ID=\"a;b\",Description=\"x\">\n", "a;b"},
            {"##META=<ID=1bad,Type=String>\n", "1bad"},
            {"##FORMAT=<ID=1000G,Number=1,Type=String,Description=\"x\">\n", "1000G"}
          ] do
        assert {:error, %Error{kind: :invalid_header, key: ^id, reason: :invalid_id}} =
                 VCF.parse(vcf("4.3", metadata))
      end

      assert {:error, %Error{field: :chrom, reason: :invalid_contig_name}} =
               VCF.parse(vcf("4.3", "", "chr(1)\t10\t.\tA\tC\t.\t.\t.\n"))

      assert {:error, %Error{field: :alt, reason: :invalid_allele}} =
               VCF.parse(vcf("4.3", "", "chr1\t10\t.\tA\t<a,b>\t.\t.\t.\n"))
    end
  end

  test "accepts telomeric POS 0 and rejects negative positions" do
    assert {:ok, %{records: [%{pos: 0}]}} =
             VCF.parse(vcf("4.3", "", "chr1\t0\t.\tA\tC\t.\t.\t.\n"))

    assert {:error, %Error{field: :pos, reason: :must_be_positive}} =
             VCF.parse(vcf("4.3", "", "chr1\t-1\t.\tA\tC\t.\t.\t.\n"))
  end

  test "parses the full VCF Float grammar" do
    metadata = "##INFO=<ID=F,Number=.,Type=Float,Description=\"x\">\n"

    record =
      "chr1\t10\t.\tA\tC\t.5\t.\tF=.5,-.5,+1.5,1E+05,nan,-NaN,INF,+Infinity,-inf,-INFINITY\n"

    assert {:ok, %{records: [parsed]}} = VCF.parse(vcf("4.3", metadata, record))
    assert parsed.qual == 0.5

    assert Field.get(parsed.info, "F") == [
             0.5,
             -0.5,
             1.5,
             100_000.0,
             :nan,
             :nan,
             :positive_infinity,
             :positive_infinity,
             :negative_infinity,
             :negative_infinity
           ]

    for invalid <- ~w(5. +. 1e 0x1A infinit) do
      assert {:error, %Error{reason: :expected_float}} =
               VCF.parse(vcf("4.3", metadata, "chr1\t10\t.\tA\tC\t.\t.\tF=#{invalid}\n"))
    end
  end

  test "returns structured results for invalid UTF-8 in headers and records" do
    metadata = "##FILTER=<ID=q,Description=\"\xFF\\\"\xFE\">\n"

    assert {:ok, document} = VCF.parse(vcf("4.3", metadata))

    assert [{"ID", "q"}, {"Description", "\xFF\"\xFE"}] =
             VCF.Header.definition(document.header, :filter, "q").value

    assert {:error, %Error{field: :chrom, reason: :invalid_contig_name}} =
             VCF.parse(vcf("4.3", "", "chr\xFF\t10\t.\tA\tC\t.\t.\t.\n"))
  end

  describe "multi-member gzip" do
    @first "##fileformat=VCFv4.3\n" <> @columns <> @record
    @second "chr2\t20\t.\tA\tC\t.\t.\t.\n"

    test "reads every member at any chunk split" do
      gzip =
        :zlib.gzip(@first) <> :zlib.gzip(@second) <> :zlib.gzip("chr3\t30\t.\tA\tC\t.\t.\t.\n")

      for split <- 0..byte_size(gzip) do
        <<head::binary-size(split), tail::binary>> = gzip
        chunks = Enum.reject([head, tail], &(&1 == ""))

        assert {:ok, document} = VCF.read(chunks)
        assert Enum.map(document.records, & &1.chrom) == ["chr1", "chr2", "chr3"]
      end
    end

    test "reports trailing bytes and truncated later members instead of dropping them" do
      second = :zlib.gzip(@second)
      truncated = binary_part(second, 0, byte_size(second) - 4)

      for trailing <- ["garbage", truncated] do
        assert {:error, %Error{kind: :compression_error}} =
                 VCF.read([:zlib.gzip(@first) <> trailing])
      end
    end
  end

  describe "source release" do
    defp tracked_source(content) do
      owner = self()

      Stream.resource(
        fn -> [content] end,
        fn
          [chunk] -> {[chunk], []}
          [] -> {:halt, []}
        end,
        fn _state -> send(owner, :released) end
      )
    end

    test "releases the source when the header cannot be parsed" do
      assert {:error, %Error{kind: :invalid_metadata}} =
               VCF.stream(tracked_source(vcf("4.3", "##INFO=<broken\n")))

      assert_received :released
    end

    test "releases a one-shot source when the header fails validation" do
      metadata = "##INFO=<ID=bad-id,Number=1,Type=Integer,Description=\"x\">\n"

      assert {:error, %Error{reason: :invalid_id}} =
               VCF.stream(tracked_source(vcf("4.3", metadata)))

      assert_received :released
    end
  end

  describe "path writes" do
    setup do
      {:ok, document: VCF.parse!(vcf("4.3", "")), directory: temporary_directory()}
    end

    test "keep an existing destination when the write fails", context do
      %{document: document, directory: directory} = context
      path = Path.join(directory, "existing.vcf")
      File.write!(path, "precious")
      invalid = %{hd(document.records) | pos: -1}

      assert {:error, [%Error{reason: :must_be_positive}]} =
               VCF.write(%{document | records: [invalid]}, path)

      assert File.read!(path) == "precious"
      assert File.ls!(directory) == ["existing.vcf"]
    end

    test "leave nothing behind when the record enumerable raises", context do
      %{document: document, directory: directory} = context
      path = Path.join(directory, "raised.vcf.gz")
      records = Stream.map([:boom], fn _item -> raise "boom" end)

      assert_raise RuntimeError, "boom", fn -> VCF.write(path, document.header, records) end
      assert File.ls!(directory) == []
    end

    test "can rewrite the file a stream is reading", context do
      %{directory: directory} = context
      path = Path.join(directory, "same.vcf")
      File.write!(path, vcf("4.3", "", String.duplicate(@record, 3)))

      assert :ok = path |> VCF.stream!() |> VCF.write(path)
      assert {:ok, %{records: [_first, _second, _third]}} = VCF.read(path)
      assert File.ls!(directory) == ["same.vcf"]
    end

    test "report a destination that cannot be replaced", context do
      %{document: document, directory: directory} = context
      path = Path.join(directory, "occupied")
      File.mkdir_p!(Path.join(path, "child"))

      assert {:error, %Error{kind: :write_error, value: ^path}} = VCF.write(document, path)
      assert File.ls!(directory) == ["occupied"]

      missing = Path.join([directory, "missing", "out.vcf"])

      assert {:error, %Error{kind: :write_error, value: ^missing, reason: :enoent}} =
               VCF.write(document, missing)
    end
  end

  test "encodes edited structured metadata and keeps unedited source text" do
    metadata =
      "##contig=<ID=chr1,length=100,assembly=\"b37\">\n##FILTER=<ID=q,Description=\"x\">\n"

    document = VCF.parse!(vcf("4.3", metadata))

    edited =
      Enum.map(document.header.metadata, fn
        %Metadata{key: "FILTER"} = entry ->
          %{entry | value: [{"ID", "q"}, {"Description", "edited"}]}

        entry ->
          entry
      end)

    encoded = VCF.encode!(%{document | header: %{document.header | metadata: edited}})

    assert encoded =~ "##contig=<ID=chr1,length=100,assembly=\"b37\">\n"
    assert encoded =~ "##FILTER=<ID=q,Description=\"edited\">\n"
  end
end
