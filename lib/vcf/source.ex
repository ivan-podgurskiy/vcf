defmodule VCF.Source do
  @moduledoc "A VCF input source with explicit ownership and repeatability semantics."

  alias VCF.Compression
  alias VCF.Error

  @type kind :: :path | :device | :enumerable
  @type t :: %__MODULE__{
          kind: kind(),
          value: term(),
          options: keyword(),
          reusable?: boolean(),
          claim: :atomics.atomics_ref()
        }

  @enforce_keys [:kind, :value, :options, :reusable?, :claim]
  defstruct [:kind, :value, :options, :reusable?, :claim]

  @doc "Opens a path, caller-owned I/O device, or generic binary enumerable."
  @spec open(term(), keyword()) :: {:ok, t()} | {:error, Error.t()}
  def open(source, options \\ []) do
    case Keyword.get(options, :chunk_bytes, 65_536) do
      chunk_bytes when is_integer(chunk_bytes) and chunk_bytes > 0 ->
        open_source(source, options)

      invalid ->
        {:error,
         %Error{
           kind: :invalid_option,
           key: "chunk_bytes",
           value: invalid,
           reason: :expected_positive_integer
         }}
    end
  end

  defp open_source(path, options) when is_binary(path) do
    case File.stat(path) do
      {:ok, %{type: :regular}} -> {:ok, new(:path, path, options, true)}
      {:ok, _other} -> source_error(path, :not_a_regular_file)
      {:error, reason} -> source_error(path, reason)
    end
  end

  defp open_source(device, options)
       when is_pid(device) or (is_atom(device) and device not in [nil, true, false]) do
    {:ok, new(:device, device, options, false)}
  end

  defp open_source(enumerable, options) do
    if Enumerable.impl_for(enumerable) do
      {:ok, new(:enumerable, enumerable, options, false)}
    else
      source_error(enumerable, :unsupported_source)
    end
  end

  @doc "Returns tagged physical lines, claiming one-shot sources on first use."
  @spec lines(t()) :: Enumerable.t()
  def lines(%__MODULE__{reusable?: false, claim: claim} = source) do
    case :atomics.compare_exchange(claim, 1, 0, 1) do
      :ok -> source |> chunks() |> Compression.lines(source.options)
      _already_claimed -> [{:error, %Error{kind: :source_error, reason: :already_consumed}}]
    end
  end

  def lines(%__MODULE__{} = source) do
    source |> chunks() |> Compression.lines(source.options)
  end

  defp chunks(%__MODULE__{kind: :path, value: path, options: options}) do
    chunk_bytes = Keyword.get(options, :chunk_bytes, 65_536)

    Stream.resource(
      fn -> File.open(path, [:read, :raw, :binary]) end,
      &read_chunk(&1, chunk_bytes, path),
      &close_path/1
    )
  end

  defp chunks(%__MODULE__{kind: :device, value: device, options: options}) do
    chunk_bytes = Keyword.get(options, :chunk_bytes, 65_536)

    Stream.resource(fn -> {:ok, device} end, &read_chunk(&1, chunk_bytes, device), fn _ -> :ok end)
  end

  defp chunks(%__MODULE__{kind: :enumerable, value: enumerable}), do: enumerable

  defp read_chunk(:failed, _chunk_bytes, _value), do: {:halt, :failed}
  defp read_chunk({:error, reason}, _chunk_bytes, value), do: read_error(value, reason)

  defp read_chunk({:ok, device}, chunk_bytes, value) do
    case IO.binread(device, chunk_bytes) do
      data when is_binary(data) -> {[data], {:ok, device}}
      :eof -> {:halt, {:ok, device}}
      {:error, reason} -> read_error(value, reason)
    end
  end

  # Tagged privately so a caller's enumerable cannot pass itself off as a source failure.
  defp read_error(value, reason) do
    {:error, error} = source_error(value, reason)
    {[{:vcf_source_error, error}], :failed}
  end

  defp close_path({:ok, device}), do: File.close(device)
  defp close_path(_failed), do: :ok

  defp new(kind, value, options, reusable?) do
    %__MODULE__{
      kind: kind,
      value: value,
      options: options,
      reusable?: reusable?,
      claim: :atomics.new(1, [])
    }
  end

  defp source_error(value, reason) do
    {:error, %Error{kind: :source_error, value: value, reason: reason}}
  end
end
