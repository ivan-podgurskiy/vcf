# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [1.0.2] - 2026-12-24

### Fixed

- Encoding and writing reject text that would add a column or a line, such as a
  newline in a record ID or a tab in a sample name, with `:encoding_error`,
  also with `validate: false`. Earlier versions wrote the extra data.
- VCF 4.1 and 4.2 output rejects `;`, tabs, and newlines in INFO strings, and
  `:`, tabs, and newlines in FORMAT strings. Those versions cannot
  percent-encode them.
- Malformed headers and records return `:encoding_error` instead of raising.
- A file that cannot be opened or a failing device returns `:source_error`
  instead of raising `File.Error` or `IO.StreamError`.

## [1.0.1] - 2026-12-24

### Fixed

- VCF 4.3–4.5 headers no longer reject valid IDs: contig names follow the
  SAM reference-name grammar (`1`, `HLA-A*01:01:01:01`), `##ALT` IDs may
  contain colons (`DEL:ME`), `##FILTER` IDs may start with a digit, and the
  legacy INFO key `1000G` is accepted.
- CHROM in VCF 4.3–4.5 also accepts the same contig grammar, so names
  containing `:` or `;` parse. Every name 1.0.0 accepted is still accepted.
- Symbolic alternate alleles accept any ID without whitespace, commas, or
  angle brackets, for example `<HLA-A>`.
- POS `0` is accepted as a telomeric position.
- Float values accept the full grammar: a missing integer part (`.5`) and
  case-insensitive `nan`, `inf`, and `infinity` with an optional sign.
- Multi-member gzip input is read to the end. Version 1.0.0 silently stopped
  after the first member. Bytes after the last member are now a
  `:compression_error` instead of being ignored.
- Invalid UTF-8 in a structured header line returns a result instead of
  raising `FunctionClauseError`, and in CHROM no longer raises
  `ArgumentError`.
- Path writes go to a temporary sibling file that is renamed into place on
  success. A failed write no longer truncates or deletes an existing
  destination, a raising record enumerable no longer leaves a partial file,
  and a stream can be written back to the path it reads.
- Structured metadata whose `value` was edited is encoded from the edited
  value. Version 1.0.0 always wrote the original `raw` line.
- A header that fails to parse or validate releases its source. Version 1.0.0
  leaked one file handle per failed path read.
- A non-positive or non-integer `:chunk_bytes` returns `:invalid_option`.
  Version 1.0.0 looped forever on `0` and raised `File.Error` on negatives.
- `nil`, `true`, and `false` sources return `:unsupported_source` instead of
  raising `IO.StreamError`.

## [1.0.0] - 2026-08-22

### Added

- Pure-Elixir parsing and canonical writing for VCF 4.1 through 4.5.
- Typed headers, records, fields, samples, and arbitrary-ploidy genotypes.
- Explicit version profiles with type, cardinality, allele, and phasing validation.
- Strict and permissive modes with machine-readable errors and warnings.
- Bounded-memory streams for paths, I/O devices, and one-shot enumerables.
- Sequential plain, gzip, and concatenated BGZF input plus gzip output.
- Stable metadata, INFO, FORMAT, sample, record, and alternate-allele ordering.
- Property, version-fixture, robustness, and million-record streaming coverage.

[1.0.2]: https://github.com/ivan-podgurskiy/vcf/releases/tag/v1.0.2
[1.0.1]: https://github.com/ivan-podgurskiy/vcf/releases/tag/v1.0.1
[1.0.0]: https://github.com/ivan-podgurskiy/vcf/releases/tag/v1.0.0
