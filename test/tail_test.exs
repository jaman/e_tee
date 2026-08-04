defmodule ETee.TailTest do
  use ExUnit.Case, async: true

  alias ETee.Tail

  defp feed(tail, chunks), do: Enum.reduce(chunks, tail, &Tail.push(&2, &1))

  describe "keeping the last lines" do
    test "keeps everything while it fits" do
      tail = feed(Tail.new(5), ["one\n", "two\n"])

      assert Tail.to_binary(tail) == "one\ntwo\n"
    end

    test "drops the oldest lines once the limit is passed" do
      tail = feed(Tail.new(2), ["one\n", "two\n", "three\n"])

      assert Tail.to_binary(tail) == "two\nthree\n"
    end

    test "a line split across chunks is still one line" do
      tail = feed(Tail.new(3), ["par", "tial", " line\n", "next\n"])

      assert Tail.to_binary(tail) == "partial line\nnext\n"
    end

    test "keeps an unfinished last line" do
      tail = feed(Tail.new(3), ["done\n", "still typ"])

      assert Tail.to_binary(tail) == "done\nstill typ"
    end

    test "carriage returns do not end a line" do
      tail = feed(Tail.new(2), ["one\r\n", "two\r\n"])

      assert Tail.to_binary(tail) == "one\r\ntwo\r\n"
    end
  end

  describe "a limit of zero" do
    test "keeps nothing, which is how a firehose is watched without being stored" do
      tail = feed(Tail.new(0), ["one\n", "two\n", "three"])

      assert Tail.to_binary(tail) == ""
    end
  end

  describe "no limit" do
    test "keeps everything" do
      tail = feed(Tail.new(:infinity), Enum.map(1..500, &"line #{&1}\n"))

      assert Tail.lines(tail) == 500
    end
  end

  describe "lines/1" do
    test "counts the lines held, unfinished ones included" do
      assert Tail.lines(feed(Tail.new(10), ["a\n", "b\n", "c"])) == 3
      assert Tail.lines(Tail.new(10)) == 0
    end
  end

  describe "bytes/1" do
    test "reports how much memory the buffer is holding" do
      tail = feed(Tail.new(10), ["hello\n"])

      assert Tail.bytes(tail) == 6
    end
  end
end
