defmodule ETee.ColorTest do
  use ExUnit.Case, async: true

  alias ETee.Color

  describe "to_rgb/1" do
    test "passes rgb through" do
      assert Color.to_rgb({10, 20, 30}) == {10, 20, 30}
    end

    test "resolves the sixteen ansi colors" do
      assert Color.to_rgb(0) == {0, 0, 0}
      assert Color.to_rgb(1) == {170, 0, 0}
      assert Color.to_rgb(7) == {170, 170, 170}
      assert Color.to_rgb(15) == {255, 255, 255}
    end

    test "resolves the 6x6x6 cube" do
      assert Color.to_rgb(16) == {0, 0, 0}
      assert Color.to_rgb(231) == {255, 255, 255}
      assert Color.to_rgb(196) == {255, 0, 0}
    end

    test "resolves the grayscale ramp" do
      assert Color.to_rgb(232) == {8, 8, 8}
      assert Color.to_rgb(255) == {238, 238, 238}
    end

    test "returns nil for default" do
      assert Color.to_rgb(:default) == nil
    end
  end

  describe "indexed?/1 and rgb?/1" do
    test "classifies" do
      assert Color.indexed?(5)
      refute Color.indexed?({1, 2, 3})
      refute Color.indexed?(:default)
      assert Color.rgb?({1, 2, 3})
      refute Color.rgb?(5)
    end
  end
end
