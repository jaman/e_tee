defmodule ETee.StyleTest do
  use ExUnit.Case, async: true

  alias ETee.Style

  defp sgr(params), do: Style.apply_sgr(Style.default(), params)

  describe "apply_sgr/2 attributes" do
    test "reset clears everything" do
      styled = sgr([[1], [4], [31]])
      assert Style.apply_sgr(styled, [[0]]) == Style.default()
    end

    test "empty params is a reset" do
      styled = sgr([[1], [31]])
      assert Style.apply_sgr(styled, []) == Style.default()
    end

    test "sets and clears bold" do
      assert Style.bold?(sgr([[1]]))
      refute Style.bold?(Style.apply_sgr(sgr([[1]]), [[22]]))
    end

    test "22 clears dim as well as bold" do
      both = sgr([[1], [2]])
      cleared = Style.apply_sgr(both, [[22]])
      refute Style.bold?(cleared)
      refute Style.dim?(cleared)
    end

    test "sets italic underline blink reverse hidden strikethrough" do
      assert Style.italic?(sgr([[3]]))
      assert Style.underline?(sgr([[4]]))
      assert Style.blink?(sgr([[5]]))
      assert Style.reverse?(sgr([[7]]))
      assert Style.hidden?(sgr([[8]]))
      assert Style.strikethrough?(sgr([[9]]))
    end

    test "21 is double underline and 24 clears both underlines" do
      dbl = sgr([[21]])
      assert Style.double_underline?(dbl)
      cleared = Style.apply_sgr(dbl, [[24]])
      refute Style.double_underline?(cleared)
      refute Style.underline?(cleared)
    end
  end

  describe "apply_sgr/2 colors" do
    test "basic foreground and background" do
      assert sgr([[31]]).fg == 1
      assert sgr([[41]]).bg == 1
      assert sgr([[37]]).fg == 7
    end

    test "bright foreground and background map to 8..15" do
      assert sgr([[91]]).fg == 9
      assert sgr([[101]]).bg == 9
    end

    test "39 and 49 reset to default" do
      assert Style.apply_sgr(sgr([[31]]), [[39]]).fg == :default
      assert Style.apply_sgr(sgr([[41]]), [[49]]).bg == :default
    end

    test "256 color via semicolon form" do
      assert sgr([[38], [5], [200]]).fg == 200
      assert sgr([[48], [5], [12]]).bg == 12
    end

    test "truecolor via semicolon form" do
      assert sgr([[38], [2], [10], [20], [30]]).fg == {10, 20, 30}
      assert sgr([[48], [2], [1], [2], [3]]).bg == {1, 2, 3}
    end

    test "256 color via colon subparam form" do
      assert sgr([[38, 5, 200]]).fg == 200
    end

    test "truecolor via colon subparam form" do
      assert sgr([[38, 2, 10, 20, 30]]).fg == {10, 20, 30}
    end

    test "truecolor colon form with colorspace id is skipped" do
      assert sgr([[38, 2, 0, 10, 20, 30]]).fg == {10, 20, 30}
    end

    test "attributes still apply after a truecolor run" do
      styled = sgr([[38], [2], [10], [20], [30], [1]])
      assert styled.fg == {10, 20, 30}
      assert Style.bold?(styled)
    end
  end
end
