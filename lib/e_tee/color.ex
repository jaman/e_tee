defmodule ETee.Color do
  @moduledoc """
  A cell colour: terminal default, a palette index, or a direct RGB triple.

  Palette indices are stored unresolved, leaving indices 0..15 open to a consumer's
  own theme. `to_rgb/1` resolves an index against the standard xterm palette.
  """

  @type rgb :: {0..255, 0..255, 0..255}
  @type t :: :default | 0..255 | rgb()

  @ansi {
    {0, 0, 0},
    {170, 0, 0},
    {0, 170, 0},
    {170, 85, 0},
    {0, 0, 170},
    {170, 0, 170},
    {0, 170, 170},
    {170, 170, 170},
    {85, 85, 85},
    {255, 85, 85},
    {85, 255, 85},
    {255, 255, 85},
    {85, 85, 255},
    {255, 85, 255},
    {85, 255, 255},
    {255, 255, 255}
  }

  @cube {0, 95, 135, 175, 215, 255}

  @doc "True when the colour is a palette index."
  @spec indexed?(t()) :: boolean()
  def indexed?(color) when is_integer(color), do: true
  def indexed?(_), do: false

  @doc "True when the colour is a direct RGB triple."
  @spec rgb?(t()) :: boolean()
  def rgb?({_, _, _}), do: true
  def rgb?(_), do: false

  @doc """
  Resolve a colour to an RGB triple using the standard xterm palette.

  Returns `nil` for `:default`, which only the consumer can resolve.
  """
  @spec to_rgb(t()) :: rgb() | nil
  def to_rgb(:default), do: nil
  def to_rgb({_, _, _} = rgb), do: rgb
  def to_rgb(index) when index in 0..15, do: elem(@ansi, index)

  def to_rgb(index) when index in 16..231 do
    offset = index - 16

    {elem(@cube, div(offset, 36)), elem(@cube, rem(div(offset, 6), 6)),
     elem(@cube, rem(offset, 6))}
  end

  def to_rgb(index) when index in 232..255 do
    level = (index - 232) * 10 + 8
    {level, level, level}
  end
end
