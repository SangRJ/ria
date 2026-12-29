defmodule Ria.Phoenix.DrawerHTMLTest do
  use ExUnit.Case, async: true
  doctest Ria.Phoenix.DrawerHTML

  alias Ria.Phoenix.DrawerHTML

  test "an answer streaming in shows no Sources line, however it starts" do
    assert DrawerHTML.streaming_text("Sources: stock.view") == ""
    assert DrawerHTML.streaming_text("Open Stock.\n  Source: stock") == "Open Stock."
    assert DrawerHTML.streaming_text("Open Stock.\nSou") == "Open Stock.\nSou"
  end
end
