defmodule Ria.Markdown do
  @moduledoc """
  Renders an answer or an article as HTML that is safe to put in a page:
  Markdown's own formatting only, every piece of text escaped, and links
  only to the host's own pages.

    * Raw HTML written inline is shown as text; a block of raw HTML is
      dropped.
    * Images are dropped.
    * A link that isn't a path on the same site (`/inventory/stock`)
      becomes its text.
    * Text is kept as written: `--` stays two hyphens, and a bare URL is
      not made a link.
    * Elements keep no attributes but a link's `href` and a numbered list's
      `start`, so the host styles them.

  The result is `{:safe, iodata}`, which Phoenix templates put in a page as
  it is.
  """

  @tags ~w(p strong em del code pre ul ol li blockquote h1 h2 h3 h4 h5 h6 table thead tbody tr th td)
  @void ~w(br hr)

  @doc """
  `markdown` as safe HTML.

  Options:

    * `:link_attributes`: `{name, value}` pairs added to every link, such as
      `[{"data-phx-link", "redirect"}, {"data-phx-link-state", "push"}]` so
      that a LiveView page follows it without reloading.

  ## Examples

      iex> {:safe, html} = Ria.Markdown.to_html("Open **Stock** <b>now</b>")
      iex> IO.iodata_to_binary(html)
      "<p>Open <strong>Stock</strong> &lt;b&gt;now&lt;/b&gt;</p>"

      iex> {:safe, html} = Ria.Markdown.to_html("[Stock](/inventory/stock), [elsewhere](https://example.com)")
      iex> IO.iodata_to_binary(html)
      ~s(<p><a href="/inventory/stock">Stock</a>, elsewhere</p>)
  """
  @spec to_html(String.t(), keyword()) :: {:safe, iodata()}
  def to_html(markdown, opts \\ []) when is_binary(markdown) do
    {_status, ast, _messages} =
      EarmarkParser.as_ast(markdown, smartypants: false, pure_links: false)

    links = Enum.map(Keyword.get(opts, :link_attributes, []), &attribute/1)
    {:safe, nodes(ast, links)}
  end

  defp nodes(nodes, links), do: Enum.map(nodes, &node(&1, links))

  defp node(text, _links) when is_binary(text), do: escape(text)
  defp node({_tag, _attrs, _children, %{verbatim: true}}, _links), do: []
  defp node({tag, _attrs, _children, _meta}, _links) when tag in @void, do: ["<", tag, ">"]
  defp node({"img", _attrs, _children, _meta}, _links), do: []

  defp node({"a", attrs, children, _meta}, links) do
    href = value(attrs, "href")

    if same_site?(href) do
      [~s(<a href="), escape(href), ~s("), links, ">", nodes(children, links), "</a>"]
    else
      nodes(children, links)
    end
  end

  defp node({"ol", attrs, children, _meta}, links) do
    start = value(attrs, "start")
    start = if start && start =~ ~r/\A\d{1,6}\z/, do: [~s( start="), start, ~s(")], else: []
    ["<ol", start, ">", nodes(children, links), "</ol>"]
  end

  defp node({tag, _attrs, children, _meta}, links) when tag in @tags,
    do: ["<", tag, ">", nodes(children, links), "</", tag, ">"]

  # Any other element (a comment, an unknown tag): its text, if any.
  defp node({tag, _attrs, children, _meta}, links) when is_binary(tag) and is_list(children),
    do: nodes(children, links)

  defp node(_other, _links), do: []

  defp value(attrs, name) do
    Enum.find_value(attrs, fn
      {^name, value} when is_binary(value) -> value
      _other -> nil
    end)
  end

  # A path on this site: "/stock", not "//evil.test", "/\\evil.test" (which
  # browsers read as "//"), "javascript:..." or one with control characters.
  defp same_site?(href) when is_binary(href),
    do: href =~ ~r{\A/(?![/\\])[^\s\\\x00-\x1f\x7f]*\z}u

  defp same_site?(_href), do: false

  defp attribute({name, value}) do
    name = to_string(name)

    unless name =~ ~r/\A[a-z][a-z0-9-]*\z/ do
      raise ArgumentError, "not an attribute name: #{inspect(name)}"
    end

    [" ", name, ~s(="), escape(to_string(value)), ~s(")]
  end

  defp escape(text) do
    String.replace(text, ["&", "<", ">", ~s("), "'"], fn
      "&" -> "&amp;"
      "<" -> "&lt;"
      ">" -> "&gt;"
      ~s(") -> "&quot;"
      "'" -> "&#39;"
    end)
  end
end
