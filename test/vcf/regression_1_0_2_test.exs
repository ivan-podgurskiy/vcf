defmodule VCF.Regression102Test do
  use ExUnit.Case, async: true

  alias VCF.Error
  alias VCF.Field
  alias VCF.Metadata
  alias VCF.Sample

  defp document(version) do
    VCF.parse!(
      "##fileformat=VCFv#{version}\n" <>
        "##INFO=<ID=S,Number=1,Type=String,Description=\"x\">\n" <>
        "##FORMAT=<ID=T,Number=1,Type=String,Description=\"x\">\n" <>
        "##source=a\n" <>
        "#CHROM\tPOS\tID\tREF\tALT\tQUAL\tFILTER\tINFO\tFORMAT\tone\n" <>
        "chr1\t10\t.\tA\tC\t.\t.\tS=a\tT\tb\n"
    )
  end

  defp with_record(document, changes) do
    [record] = document.records
    %{document | records: [struct!(record, changes)]}
  end

  defp info(value), do: [%Field{key: "S", value: value}]

  defp sample(value),
    do: [%Sample{name: "one", values: [%Field{key: "T", value: value}]}]

  defp temporary_path do
    path = Path.join(System.tmp_dir!(), "vcf-102-#{System.unique_integer([:positive])}.vcf")
    on_exit(fn -> File.rm(path) end)
    path
  end

  test "rejects text that would add columns or lines, with and without validation" do
    injected = "a\nchr9\t1\t.\tA\tC\t.\t.\t."

    changes = [
      chrom: injected,
      ref: injected,
      ids: [injected],
      ids: ["a;b"],
      alt: ["C,G"],
      filter: ["a\tb"],
      info: [%Field{key: "S\n", value: "a"}],
      format: ["T:U"]
    ]

    for change <- changes, validate <- [true, false] do
      assert {:error, %Error{kind: :encoding_error}} =
               VCF.encode(with_record(document("4.3"), [change]), validate: validate)
    end
  end

  test "rejects delimiters in 4.1 and 4.2 values that cannot be percent-encoded" do
    for value <- ["a;b", "a\nb", "a\tb"], version <- ~w(4.1 4.2) do
      assert {:error, %Error{kind: :encoding_error, field: :info}} =
               VCF.encode(with_record(document(version), info: info(value)))
    end

    assert {:error, %Error{kind: :encoding_error, field: :samples}} =
             VCF.encode(with_record(document("4.2"), samples: sample("a:b")))
  end

  test "still writes values that are legal or percent-encodable" do
    assert {:ok, _} = VCF.encode(with_record(document("4.2"), info: info("a:b,c=d")))
    assert {:ok, _} = VCF.encode(with_record(document("4.2"), samples: sample("a;b")))

    value = "a\n;:\tb"

    encoded =
      VCF.encode!(with_record(document("4.3"), info: info(value), samples: sample(value)))

    assert [%{info: [%{value: ^value}]}] = VCF.parse!(encoded).records
  end

  test "rejects header text that would add lines" do
    document = document("4.3")

    for header <- [
          %{document.header | samples: ["one\ttwo"]},
          %{document.header | samples: ["one\n"]},
          %{document.header | metadata: [%Metadata{key: "source", value: "a\n##b=c"}]}
        ] do
      assert {:error, %Error{kind: :encoding_error}} =
               VCF.encode(%{document | header: header}, validate: false)
    end
  end

  test "returns errors for malformed structs instead of raising" do
    document = document("4.3")

    for change <- [ids: "rs1", alt: nil, info: [:bad], samples: [:bad], format: nil, pos: "1"] do
      assert {:error, %Error{kind: :encoding_error}} =
               VCF.encode(with_record(document, [change]))
    end

    assert {:error, %Error{kind: :encoding_error, field: :version}} =
             VCF.encode(%{document | header: %{document.header | version: nil}})

    assert {:error, %Error{reason: :expected_record}} =
             VCF.encode(%{document | records: [:bad]})

    nil_number = %Metadata{
      key: "INFO",
      value: %VCF.FieldDefinition{id: "Z", type: :integer, description: "x"}
    }

    header = %{document.header | metadata: [%Metadata{key: "PEDIGREE", value: [:bad]}]}

    assert {:error, %Error{kind: :encoding_error, field: :metadata}} =
             VCF.encode(%{document | header: header}, validate: false)

    header = %{document.header | metadata: [nil_number]}

    assert {:error, %Error{kind: :encoding_error, field: :metadata}} =
             VCF.encode(%{document | header: header}, validate: false)
  end

  test "a failed path write leaves the destination alone" do
    path = temporary_path()
    File.write!(path, "precious")

    assert {:error, %Error{kind: :encoding_error}} =
             VCF.write(with_record(document("4.3"), ids: ["a\n"]), path)

    assert File.read!(path) == "precious"
  end

  # Windows and root ignore the mode bits this relies on.
  if match?({:unix, _}, :os.type()) and System.get_env("USER") != "root" do
    test "returns a source error when the file cannot be opened" do
      path = temporary_path()
      File.write!(path, VCF.encode!(document("4.3")))
      {:ok, stream} = VCF.stream(path)
      File.chmod!(path, 0o000)

      assert {:error, %Error{kind: :source_error, reason: :eacces}} = VCF.read(path)
      # The header is already read: the error must not be skipped along with it.
      assert [{:error, %Error{reason: :eacces}}] = Enum.to_list(stream)
      File.chmod!(path, 0o600)
    end
  end

  test "returns a source error when a device fails" do
    {:ok, device} = StringIO.open("")
    StringIO.close(device)

    assert {:error, %Error{kind: :source_error}} = VCF.read(device)
  end
end
