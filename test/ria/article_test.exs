defmodule Ria.ArticleTest do
  use ExUnit.Case, async: true
  doctest Ria.Article

  alias Ria.Article

  @header ~S"""
  %{
    id: "inventory.adjustments.create",
    kind: :task,
    title: "Record a stock adjustment",
    summary: "Increase or decrease stock on hand, with a reason.",
    page: "/inventory/adjustments",
    module: "inventory",
    requires: ["inventory.create", "inventory.full"],
    audience: :tenant,
    keywords: ["write off"],
    questions: ["How do I write off damaged stock?"],
    related: ["inventory.adjustments.approve"]
  }
  """

  defp article(header \\ @header, body \\ "1. Open **Inventory**."),
    do: header <> "---\n" <> body

  # A minimal valid header with `extra` (a string of `key: value` pairs) added.
  defp minimal(extra \\ ""),
    do: ~s(%{id: "a", kind: :concept, title: "T", summary: "S"#{extra}}\n)

  describe "parse/2" do
    test "reads every field, the body and the source" do
      assert {:ok, %Article{} = a} = Article.parse(article(), "priv/a.md")

      assert a.id == "inventory.adjustments.create"
      assert a.kind == :task
      assert a.title == "Record a stock adjustment"
      assert a.summary == "Increase or decrease stock on hand, with a reason."
      assert a.page == "/inventory/adjustments"
      assert a.module == "inventory"
      assert a.requires == ["inventory.create", "inventory.full"]
      assert a.audience == :tenant
      assert a.keywords == ["write off"]
      assert a.questions == ["How do I write off damaged stock?"]
      assert a.related == ["inventory.adjustments.approve"]
      assert a.body == "1. Open **Inventory**."
      assert a.source == "priv/a.md"
    end

    test "fills in defaults for optional fields" do
      assert {:ok, a} = Article.parse(article(minimal(), "Body."))

      assert %Article{
               page: nil,
               module: nil,
               requires: [],
               audience: :tenant,
               keywords: [],
               questions: [],
               related: [],
               source: nil
             } = a
    end

    test "accepts Windows line endings" do
      content = String.replace(article(), "\n", "\r\n")
      assert {:ok, %Article{body: "1. Open **Inventory**."}} = Article.parse(content)
    end

    test "keeps later --- lines in the body, such as Markdown rules" do
      assert {:ok, a} = Article.parse(article(@header, "Before.\n---\nAfter."))
      assert a.body == "Before.\n---\nAfter."
    end

    test "needs a --- line between header and body" do
      assert Article.parse(@header <> "1. Open **Inventory**.") == {:error, :no_separator}
    end

    test "rejects a header that isn't valid Elixir" do
      assert Article.parse(article("%{id: \"a\",\n")) == {:error, {:header, :syntax}}
    end

    test "rejects a header that isn't a map" do
      assert Article.parse(article("[id: \"a\"]\n")) == {:error, {:header, :not_a_map}}
    end

    test "never runs code in the header" do
      for header <- [
            minimal(~s|, keywords: [System.cmd("whoami", [])]|),
            minimal(~S|, keywords: ["#{File.rm!("x")}"]|),
            minimal(", keywords: some_variable")
          ] do
        assert Article.parse(article(header)) == {:error, {:header, :not_literal}}
      end
    end

    test "names missing required fields" do
      assert Article.parse(article("%{id: \"a\"}\n")) ==
               {:error, {:missing, [:kind, :title, :summary]}}
    end

    test "needs a page for tasks and pages, not for concepts" do
      for kind <- [":task", ":page"] do
        header = ~s(%{id: "a", kind: #{kind}, title: "T", summary: "S"}\n)
        assert Article.parse(article(header)) == {:error, {:missing, [:page]}}
      end

      assert {:ok, _} = Article.parse(article(minimal()))
    end

    test "rejects unknown fields so a typo is caught" do
      assert Article.parse(article(minimal(", reqires: [], colour: 1"))) ==
               {:error, {:unknown, [:colour, :reqires]}}
    end

    test "rejects invalid values" do
      cases = [
        {~s(%{id: "Bad Id", kind: :concept, title: "T", summary: "S"}\n), :id},
        {~s(%{id: "a", kind: :guide, title: "T", summary: "S"}\n), :kind},
        {~s(%{id: "a", kind: :concept, title: " ", summary: "S"}\n), :title},
        {minimal(~s(, page: "inventory/items")), :page},
        {minimal(~s(, module: "")), :module},
        {minimal(", audience: :everyone"), :audience},
        {minimal(~s(, requires: "inventory.view")), :requires},
        {minimal(~s(, keywords: ["ok", ""])), :keywords},
        {minimal(", related: [:sod]"), :related}
      ]

      for {header, field} <- cases do
        assert Article.parse(article(header)) == {:error, {:invalid, field}},
               "expected #{inspect(field)} to be rejected"
      end
    end

    test "accepts ids made of lower-case words joined by . - or _" do
      for id <- ["sod", "inventory.counts.approve", "nrv-review", "item_units", "vat16"] do
        header = ~s(%{id: "#{id}", kind: :concept, title: "T", summary: "S"}\n)
        assert {:ok, %Article{id: ^id}} = Article.parse(article(header))
      end
    end

    test "rejects an empty body" do
      assert Article.parse(article(@header, "  \n ")) == {:error, :blank_body}
    end

    test "reads a draft, and only true or false as one" do
      assert {:ok, %Article{draft: true}} = Article.parse(article(minimal(", draft: true")))
      assert {:ok, %Article{draft: false}} = Article.parse(article(minimal()))

      assert Article.parse(article(minimal(~s(, draft: "yes")))) ==
               {:error, {:invalid, :draft}}
    end
  end

  describe "cast/1" do
    defp params(extra) do
      Map.merge(
        %{
          "id" => "custom.write-off",
          "kind" => "task",
          "title" => "Write off damaged stock",
          "summary" => "Take damaged goods out of stock.",
          "page" => "/stock/adjustments",
          "body" => "1. Open **Stock > Adjustments**.\r\n2. Click **Write off**."
        },
        extra
      )
    end

    test "builds an article from a form's text" do
      assert {:ok, %Article{} = a} =
               Article.cast(
                 params(%{
                   "module" => " stock ",
                   "requires" => "stock.create,\nstock.full, ",
                   "keywords" => "write off, damaged, write off",
                   "questions" => "How do I write off stock?\n\nWhat if it broke, in transit?",
                   "related" => "stock.approve",
                   "draft" => "true",
                   "unknown" => "ignored"
                 })
               )

      assert a.id == "custom.write-off"
      assert a.kind == :task
      assert a.module == "stock"
      assert a.requires == ["stock.create", "stock.full"]
      assert a.keywords == ["write off", "damaged"]
      assert a.questions == ["How do I write off stock?", "What if it broke, in transit?"]
      assert a.related == ["stock.approve"]
      assert a.audience == :tenant
      assert a.draft
      assert a.body == "1. Open **Stock > Adjustments**.\n2. Click **Write off**."
      assert a.source == nil
    end

    test "takes atom keys, atoms and lists, as from code or JSON" do
      assert {:ok, %Article{kind: :concept, audience: :platform, keywords: ["a", "b"]}} =
               Article.cast(%{
                 id: "c",
                 kind: :concept,
                 title: "C",
                 summary: "S",
                 audience: :platform,
                 keywords: [" a ", "b", ""],
                 draft: false,
                 body: "Body."
               })
    end

    test "a JSON null audience is the tenant's, and draft is off unless true" do
      assert {:ok, %Article{audience: :tenant, draft: false}} =
               Article.cast(params(%{"audience" => nil, "draft" => "on"}))
    end

    test "lists every problem, worded for a form" do
      assert Article.cast(%{"id" => "Bad Id", "kind" => "guide", "body" => " "}) ==
               {:error,
                [
                  id: "use lower-case letters and digits, with . - or _ between words",
                  kind: "must be task, page or concept",
                  title: "can't be blank",
                  summary: "can't be blank",
                  body: "can't be blank"
                ]}

      assert Article.cast(
               params(%{
                 "id" => "",
                 "page" => "stock/adjustments",
                 "audience" => "everyone",
                 "requires" => [1, 2],
                 "keywords" => %{"a" => 1}
               })
             ) ==
               {:error,
                [
                  id: "can't be blank",
                  page: "must be a route, such as /stock/adjustments",
                  audience: "must be tenant or platform",
                  requires: "must be a list of text",
                  keywords: "must be a list of text"
                ]}
    end

    test "keeps what a form sends within limits" do
      long = String.duplicate("a", 301)

      assert {:error, errors} =
               Article.cast(
                 params(%{
                   "title" => String.duplicate("t", 201),
                   "summary" => String.duplicate("s", 501),
                   "module" => String.duplicate("m", 101),
                   "keywords" => Enum.map(1..51, &"k#{&1}"),
                   "questions" => long,
                   "body" => String.duplicate("b", 50_001)
                 })
               )

      assert errors == [
               title: "must be at most 200 characters",
               summary: "must be at most 500 characters",
               module: "must be at most 100 characters",
               keywords: "may hold at most 50",
               questions: "must be at most 300 characters",
               body: "must be at most 50000 characters"
             ]
    end

    test "a concept needs no page; a page needs one" do
      assert {:ok, %Article{page: nil}} =
               Article.cast(params(%{"kind" => "concept", "page" => ""}))

      assert {:error, [page: "is needed for a task or a page"]} =
               Article.cast(params(%{"kind" => "page", "page" => nil}))
    end
  end

  describe "to_markdown/1" do
    test "gives back a file parse/2 reads as the same article" do
      {:ok, article} =
        Article.cast(%{
          "id" => "custom.quotes",
          "kind" => "task",
          "title" => ~s(Quote "special" prices),
          "summary" => "Prices with #{"\#{interpolation}"} and \\ slashes.",
          "page" => "/sales/quotes",
          "module" => "sales",
          "audience" => "platform",
          "requires" => "sales.create",
          "keywords" => "quote, estimate",
          "questions" => "How do I quote?",
          "related" => "sales.orders",
          "draft" => true,
          "body" => "1. Open **Sales**.\n---\n2. Done."
        })

      markdown = Article.to_markdown(article)
      assert {:ok, parsed} = Article.parse(markdown)
      assert parsed == article
    end

    test "leaves out fields at their defaults" do
      {:ok, article} = Article.parse(article(minimal(), "Body."))
      markdown = Article.to_markdown(article)

      refute markdown =~ "audience"
      refute markdown =~ "draft"
      refute markdown =~ "keywords"
      assert {:ok, ^article} = Article.parse(markdown)
    end

    test "the header stays plain data whatever the text holds" do
      {:ok, article} =
        Article.cast(%{
          "id" => "x",
          "kind" => "concept",
          "title" => ~S|#{System.halt()}|,
          "summary" => "S",
          "body" => "B"
        })

      assert {:ok, %Article{title: ~S|#{System.halt()}|}} =
               article |> Article.to_markdown() |> Article.parse()
    end
  end
end
