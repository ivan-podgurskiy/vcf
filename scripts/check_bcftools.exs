# `--required` turns a missing bcftools into a failure, so CI cannot pass by skipping.
case System.find_executable("bcftools") do
  nil ->
    if "--required" in System.argv() do
      IO.puts(:stderr, "bcftools not found; conformance cross-check is required")
      System.halt(1)
    end

    IO.puts("bcftools not found; conformance cross-check skipped")

  executable ->
    for version <- VCF.supported_versions() do
      fixture = "../test/fixtures/v#{String.replace(version, ".", "_")}/spec.vcf"
      encoded = fixture |> Path.expand(__DIR__) |> VCF.read!() |> VCF.encode!()

      path =
        Path.join(System.tmp_dir!(), "vcf-bcftools-#{System.unique_integer([:positive])}.vcf")

      try do
        File.write!(path, encoded)

        case System.cmd(executable, ["view", "-Ov", path], stderr_to_stdout: true) do
          {_output, 0} ->
            IO.puts("bcftools accepted the encoded VCF #{version} fixture")

          {output, status} ->
            IO.puts(:stderr, "bcftools rejected VCF #{version} (exit #{status}):\n#{output}")
            System.halt(1)
        end
      after
        File.rm(path)
      end
    end
end
