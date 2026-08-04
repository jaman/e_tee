defmodule ETee.Tail do
  @moduledoc """
  The last `limit` lines of a stream, kept as they arrive.

      tail = ETee.Tail.new(1000)
      tail = ETee.Tail.push(tail, "some output\\n")
      ETee.Tail.to_binary(tail)

  The limit is a line count. A limit of `0` keeps nothing and discards every push;
  `:infinity` keeps everything. Bytes are stored exactly as pushed, so a line split
  across pushes is still one line and carriage returns do not end one.

  Pushing appends and does not touch what is already held. The buffer is trimmed back to
  `limit` lines once it has grown well past the limit, and again on every read, so
  `to_binary/1`, `lines/1` and `bytes/1` all report the trimmed buffer.
  """

  defstruct chunks: [], bytes: 0, newlines: 0, limit: 1000

  @type t :: %__MODULE__{
          chunks: [binary()],
          bytes: non_neg_integer(),
          newlines: non_neg_integer(),
          limit: non_neg_integer() | :infinity
        }

  @slack_lines 5_000

  @doc "An empty buffer keeping at most `limit` lines."
  @spec new(non_neg_integer() | :infinity) :: t()
  def new(limit \\ 1000), do: %__MODULE__{limit: limit}

  @doc "Append bytes, discarding them entirely when the limit is `0`."
  @spec push(t(), binary()) :: t()
  def push(%__MODULE__{limit: 0} = tail, _bytes), do: tail

  def push(%__MODULE__{} = tail, bytes) when is_binary(bytes) do
    %{
      tail
      | chunks: [bytes | tail.chunks],
        bytes: tail.bytes + byte_size(bytes),
        newlines: tail.newlines + count_newlines(bytes)
    }
    |> compact_if_large()
  end

  defp count_newlines(bytes), do: bytes |> :binary.matches("\n") |> length()

  defp compact_if_large(%__MODULE__{limit: :infinity} = tail), do: tail

  defp compact_if_large(%__MODULE__{newlines: newlines, limit: limit} = tail)
       when newlines > limit + @slack_lines do
    compact(tail)
  end

  defp compact_if_large(tail), do: tail

  defp compact(%__MODULE__{limit: :infinity} = tail), do: tail

  defp compact(%__MODULE__{newlines: newlines, limit: limit} = tail) when newlines > limit do
    kept = tail |> joined() |> last_lines(limit)

    %{tail | chunks: [kept], bytes: byte_size(kept), newlines: count_newlines(kept)}
  end

  defp compact(tail), do: tail

  defp joined(%__MODULE__{chunks: chunks}), do: chunks |> Enum.reverse() |> IO.iodata_to_binary()

  defp last_lines(binary, limit) do
    case :binary.matches(binary, "\n") do
      breaks when length(breaks) <= limit ->
        binary

      breaks ->
        {position, length} = Enum.at(breaks, length(breaks) - limit - 1)
        start = position + length

        binary_part(binary, start, byte_size(binary) - start)
    end
  end

  @doc "Everything held, oldest first."
  @spec to_binary(t()) :: binary()
  def to_binary(%__MODULE__{} = tail), do: tail |> compact() |> joined()

  @doc "How many lines are held, counting an unfinished one."
  @spec lines(t()) :: non_neg_integer()
  def lines(%__MODULE__{} = tail) do
    compacted = compact(tail)
    partial = if ends_with_newline?(compacted), do: 0, else: 1

    compacted.newlines + partial
  end

  defp ends_with_newline?(%__MODULE__{bytes: 0}), do: true
  defp ends_with_newline?(%__MODULE__{chunks: [last | _rest]}), do: String.ends_with?(last, "\n")
  defp ends_with_newline?(_tail), do: true

  @doc "How many bytes are held."
  @spec bytes(t()) :: non_neg_integer()
  def bytes(%__MODULE__{} = tail), do: compact(tail).bytes

  @doc "Whether the buffer has reached its limit and is dropping lines."
  @spec full?(t()) :: boolean()
  def full?(%__MODULE__{limit: :infinity}), do: false
  def full?(%__MODULE__{newlines: newlines, limit: limit}), do: newlines >= limit
end
