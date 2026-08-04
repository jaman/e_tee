defmodule ETee.Scrollback do
  @moduledoc """
  A bounded history of rows that have scrolled off the top of the screen.

  Rows are pushed one at a time and read newest-last. The bound is a row count; once
  it is reached, each push drops the oldest row.
  """

  defstruct rows: :queue.new(), count: 0, limit: 1000

  @type t :: %__MODULE__{rows: :queue.queue(), count: non_neg_integer(), limit: non_neg_integer()}

  @doc "An empty history holding at most `limit` rows."
  @spec new(non_neg_integer()) :: t()
  def new(limit \\ 1000) when limit >= 0, do: %__MODULE__{limit: limit}

  @doc "Append a row, dropping the oldest when the limit is reached."
  @spec push(t(), term()) :: t()
  def push(%__MODULE__{limit: 0} = history, _row), do: history

  def push(%__MODULE__{count: count, limit: limit, rows: rows} = history, row)
      when count >= limit do
    {_dropped, rows} = :queue.out(rows)
    %{history | rows: :queue.in(row, rows)}
  end

  def push(%__MODULE__{count: count, rows: rows} = history, row) do
    %{history | rows: :queue.in(row, rows), count: count + 1}
  end

  @doc "Append several rows, oldest first."
  @spec push_many(t(), [term()]) :: t()
  def push_many(history, rows), do: Enum.reduce(rows, history, &push(&2, &1))

  @doc "How many rows are held."
  @spec size(t()) :: non_neg_integer()
  def size(%__MODULE__{count: count}), do: count

  @doc "Every held row, oldest first."
  @spec to_list(t()) :: [term()]
  def to_list(%__MODULE__{rows: rows}), do: :queue.to_list(rows)

  @doc "The newest `count` rows, oldest first."
  @spec recent(t(), non_neg_integer()) :: [term()]
  def recent(%__MODULE__{} = history, count) do
    list = to_list(history)
    Enum.drop(list, max(length(list) - count, 0))
  end

  @doc "Discard every held row."
  @spec clear(t()) :: t()
  def clear(%__MODULE__{} = history), do: %{history | rows: :queue.new(), count: 0}
end
