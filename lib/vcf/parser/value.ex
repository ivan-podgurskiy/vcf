defmodule VCF.Parser.Value do
  @moduledoc false

  alias VCF.Error

  @type value ::
          integer()
          | float()
          | :nan
          | :positive_infinity
          | :negative_infinity
          | String.t()
          | nil

  @spec parse(String.t(), VCF.FieldDefinition.field_type()) ::
          {:ok, value()} | {:error, Error.t()}
  def parse(".", _type), do: {:ok, nil}

  def parse(value, :integer) do
    case Integer.parse(value) do
      {integer, ""} -> {:ok, integer}
      _failure -> error(value, :expected_integer)
    end
  end

  def parse(value, :float) do
    # VCF 4.3+ spells the special values case-insensitively with an optional sign.
    case String.downcase(value) do
      special when special in ["nan", "+nan", "-nan"] ->
        {:ok, :nan}

      special when special in ["inf", "+inf", "infinity", "+infinity"] ->
        {:ok, :positive_infinity}

      special when special in ["-inf", "-infinity"] ->
        {:ok, :negative_infinity}

      _finite ->
        parse_finite_float(value)
    end
  end

  def parse(value, :character) do
    if String.length(value) == 1 do
      {:ok, value}
    else
      error(value, :expected_character)
    end
  end

  def parse(value, :string), do: {:ok, value}
  def parse(value, :flag), do: error(value, :flag_has_value)

  @spec parse_list(String.t(), VCF.FieldDefinition.field_type()) ::
          {:ok, [value()]} | {:error, Error.t()}
  def parse_list(value, type) do
    value
    |> String.split(",", trim: false)
    |> Enum.reduce_while({:ok, []}, fn item, {:ok, values} ->
      case parse(item, type) do
        {:ok, parsed} -> {:cont, {:ok, [parsed | values]}}
        {:error, error} -> {:halt, {:error, error}}
      end
    end)
    |> case do
      {:ok, values} -> {:ok, Enum.reverse(values)}
      error -> error
    end
  end

  defp parse_finite_float(value) do
    # Float.parse/1 requires an integer part, but VCF allows ".5" and "-.5".
    case value |> String.replace(~r/\A([-+]?)\./, "\\g{1}0.") |> Float.parse() do
      {float, ""} -> {:ok, float}
      _failure -> error(value, :expected_float)
    end
  end

  defp error(value, reason) do
    {:error, %Error{kind: :invalid_value, value: value, reason: reason}}
  end
end
