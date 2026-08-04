defmodule ETee.ParserTest do
  use ExUnit.Case, async: true

  alias ETee.Parser

  defp events(input) when is_binary(input), do: events([input])

  defp events(chunks) do
    {_parser, events} =
      Enum.reduce(chunks, {Parser.new(), []}, fn chunk, {parser, acc} ->
        {parser, events} = Parser.parse(parser, chunk)
        {parser, acc ++ events}
      end)

    events
  end

  describe "printable text" do
    test "emits one event for a run" do
      assert events("hello") == [{:print, "hello"}]
    end

    test "splits runs around control bytes" do
      assert events("ab\ncd") == [{:print, "ab"}, {:execute, 0x0A}, {:print, "cd"}]
    end

    test "passes utf8 through intact" do
      assert events("héllo 世界") == [{:print, "héllo 世界"}]
    end

    test "holds an incomplete utf8 sequence until the rest arrives" do
      <<first::binary-size(1), second::binary>> = "世"
      assert events([first, second]) == [{:print, "世"}]
    end

    test "holds a multi-byte tail across several chunks" do
      <<a::binary-size(1), b::binary-size(1), c::binary>> = "世"
      assert events([a, b, c]) == [{:print, "世"}]
    end

    test "replaces invalid bytes rather than dropping them" do
      assert events(<<0xFF, ?a>>) == [{:print, "�a"}]
    end

    test "ignores DEL" do
      assert events(<<?a, 0x7F, ?b>>) == [{:print, "a"}, {:print, "b"}]
    end
  end

  describe "C0 controls" do
    test "emits execute for carriage return, backspace and tab" do
      assert events(<<0x0D, 0x08, 0x09>>) == [
               {:execute, 0x0D},
               {:execute, 0x08},
               {:execute, 0x09}
             ]
    end
  end

  describe "CSI" do
    test "no parameters" do
      assert events("\e[H") == [{:csi, ?H, [], [], nil}]
    end

    test "one parameter" do
      assert events("\e[5A") == [{:csi, ?A, [[5]], [], nil}]
    end

    test "several parameters" do
      assert events("\e[10;20H") == [{:csi, ?H, [[10], [20]], [], nil}]
    end

    test "a missing parameter reads as nil" do
      assert events("\e[;5H") == [{:csi, ?H, [[nil], [5]], [], nil}]
    end

    test "colon subparameters stay grouped" do
      assert events("\e[38:2:10:20:30m") == [{:csi, ?m, [[38, 2, 10, 20, 30]], [], nil}]
    end

    test "an empty colon subparameter reads as nil" do
      assert events("\e[38:2::10:20:30m") == [{:csi, ?m, [[38, 2, nil, 10, 20, 30]], [], nil}]
    end

    test "private marker is captured" do
      assert events("\e[?25h") == [{:csi, ?h, [[25]], [], ??}]
      assert events("\e[?1049l") == [{:csi, ?l, [[1049]], [], ??}]
    end

    test "intermediates are captured" do
      assert events("\e[4 q") == [{:csi, ?q, [[4]], [0x20], nil}]
    end

    test "survives being split across chunks" do
      assert events(["\e[1", "0;2", "0H"]) == [{:csi, ?H, [[10], [20]], [], nil}]
    end

    test "survives a split immediately after the bracket" do
      assert events(["\e[", "?25h"]) == [{:csi, ?h, [[25]], [], ??}]
    end

    test "survives a split between escape and bracket" do
      assert events(["\e", "[2J"]) == [{:csi, ?J, [[2]], [], nil}]
    end

    test "a parameter byte after an intermediate voids the sequence" do
      assert events("\e[1 1m") == []
    end

    test "text after a sequence still prints" do
      assert events("\e[31mred") == [{:csi, ?m, [[31]], [], nil}, {:print, "red"}]
    end

    test "clamps absurdly long parameters rather than growing without bound" do
      [{:csi, ?A, [[value]], [], nil}] = events("\e[99999999999999A")
      assert value <= 65_535
    end
  end

  describe "ESC" do
    test "two byte sequences" do
      assert events("\e7") == [{:esc, ?7, []}]
      assert events("\e=") == [{:esc, ?=, []}]
    end

    test "sequences with an intermediate" do
      assert events("\e#8") == [{:esc, ?8, [?#]}]
      assert events("\e(B") == [{:esc, ?B, [?(]}]
    end

    test "escape cancels a sequence in progress" do
      assert events("\e[12\e7") == [{:esc, ?7, []}]
    end
  end

  describe "OSC" do
    test "terminated by BEL" do
      assert events("\e]0;my title\a") == [{:osc, "0;my title"}]
    end

    test "terminated by ST" do
      assert events("\e]0;my title\e\\") == [{:osc, "0;my title"}]
    end

    test "hyperlink payload survives intact" do
      assert events("\e]8;;https://example.com\a") == [{:osc, "8;;https://example.com"}]
    end

    test "survives being split across chunks" do
      assert events(["\e]0;my ", "title\a"]) == [{:osc, "0;my title"}]
    end

    test "a split just before the terminator still terminates" do
      assert events(["\e]0;t\e", "\\"]) == [{:osc, "0;t"}]
    end
  end

  describe "strings that are consumed and discarded" do
    test "DCS is swallowed up to ST" do
      assert events("\ePsomething\e\\after") == [{:print, "after"}]
    end

    test "APC is swallowed up to ST" do
      assert events("\e_payload\e\\ok") == [{:print, "ok"}]
    end
  end
end
