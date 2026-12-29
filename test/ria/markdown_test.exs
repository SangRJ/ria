defmodule Ria.MarkdownTest do
  use ExUnit.Case, async: true
  doctest Ria.Markdown

  defp html(markdown, opts \\ []) do
    assert {:safe, iodata} = Ria.Markdown.to_html(markdown, opts)
    IO.iodata_to_binary(iodata)
  end

  test "renders an article's steps" do
    assert html("""
           Write off damaged stock:

           1. Open **Inventory → Adjustments & Counts**.
           2. Pick *Damaged* and press `Save`.
           """) ==
             "<p>Write off damaged stock:</p>" <>
               "<ol><li>Open <strong>Inventory → Adjustments &amp; Counts</strong>.</li>" <>
               "<li>Pick <em>Damaged</em> and press <code>Save</code>.</li></ol>"
  end

  test "keeps a numbered list's start, headings, quotes, tables, code and breaks, without attributes" do
    assert html("4. four\n5. five") == ~s(<ol start="4"><li>four</li><li>five</li></ol>)
    assert html("## Steps") == "<h2>Steps</h2>"
    assert html("> Note") == "<blockquote><p>Note</p></blockquote>"
    assert html("```elixir\nx < 1\n```") == "<pre><code>x &lt; 1</code></pre>"
    assert html("one  \ntwo") == "<p>one<br>two</p>"

    assert html("| A | B |\n|:--|--:|\n| 1 | 2 |") ==
             "<table><thead><tr><th>A</th><th>B</th></tr></thead>" <>
               "<tbody><tr><td>1</td><td>2</td></tr></tbody></table>"
  end

  test "shows inline HTML as text and drops blocks of it" do
    assert html("Click <b onclick=\"x()\">New</b>") ==
             "<p>Click &lt;b onclick=&quot;x()&quot;&gt;New&lt;/b&gt;</p>"

    assert html("Before\n\n<script>alert(1)</script>\n\n<div>hi</div>\n\nAfter") ==
             "<p>Before</p><p>After</p>"

    assert html("<!-- hidden -->\n\nText") == "<p>Text</p>"
  end

  test "links only to paths on the same site" do
    assert html("[Stock](/inventory/stock?tab=1)") ==
             ~s(<p><a href="/inventory/stock?tab=1">Stock</a></p>)

    for href <- [
          "https://evil.test",
          "//evil.test",
          "/a\u0001b",
          "javascript:alert(1)",
          "inventory/stock",
          "mailto:a@b.test"
        ] do
      assert html("[Go](#{href})") == "<p>Go</p>", href
    end

    # Browsers read "/\evil.test" as "//evil.test": no link keeps a backslash.
    for markdown <- ["[Go](/\\evil.test)", "[Go](</\\evil.test>)", "[Go][x]\n\n[x]: /\\evil.test"] do
      refute html(markdown) =~ ~r/href="[^"]*\\/, markdown
    end
  end

  test "neither makes links of bare URLs nor dashes of hyphens" do
    assert html("See https://evil.test -- or not") == "<p>See https://evil.test -- or not</p>"
  end

  test "drops images" do
    assert html("See ![a <chart>](/x.png)") == "<p>See </p>"
  end

  test "adds the host's attributes to links, escaped" do
    links = [{"data-phx-link", "redirect"}, {:title, ~s(a "b")}]

    assert html("[Stock](/inventory/stock)", link_attributes: links) ==
             ~s(<p><a href="/inventory/stock" data-phx-link="redirect" title="a &quot;b&quot;">Stock</a></p>)

    assert_raise ArgumentError, fn -> html("[a](/b)", link_attributes: [{"on click", "x"}]) end
  end

  test "escapes quotes and ampersands in text and links" do
    assert html("Tom's \"A&B\" [x](/a?b=1&c=2)") ==
             ~s(<p>Tom&#39;s &quot;A&amp;B&quot; <a href="/a?b=1&amp;c=2">x</a></p>)
  end

  test "renders nothing for nothing" do
    assert html("") == ""
  end
end
