defmodule Ria.PageTest do
  use ExUnit.Case, async: true

  alias Ria.Page

  doctest Ria.Page

  @pages [
    %Page{path: "/", label: "Home"},
    %Page{path: "/stock", label: "Stock", section: "Inventory"},
    %Page{path: "/counts/:id/lines/:line", label: "Count line"}
  ]

  test "name/1 leaves out a missing section" do
    assert Page.name(%Page{path: "/", label: "Home"}) == "Home"
  end

  test "opens?/2 matches routes segment by segment" do
    assert Page.opens?(@pages, "/")
    assert Page.opens?(@pages, "/stock/")
    assert Page.opens?(@pages, "/stock#totals")
    assert Page.opens?(@pages, "/counts/7/lines/3")

    refute Page.opens?(@pages, "/stock/7")
    refute Page.opens?(@pages, "/counts/7/lines")
    refute Page.opens?(@pages, "/counts/7/rows/3")
  end

  test "opens?/2 accepts only paths on the same site" do
    refute Page.opens?(@pages, "//evil.example/stock")
    refute Page.opens?(@pages, "https://evil.example/stock")
    refute Page.opens?(@pages, "stock")
    refute Page.opens?(@pages, "")
  end

  test "find/2 looks a route up exactly" do
    assert %Page{label: "Stock"} = Page.find(@pages, "/stock")
    assert Page.find(@pages, "/stock/") == nil
    assert Page.find(@pages, nil) == nil
  end
end
