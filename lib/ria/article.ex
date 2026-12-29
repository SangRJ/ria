defmodule Ria.Article do
  @moduledoc """
  One help article: a task, a page or a concept in the host system.

  An article is a Markdown file with an Elixir map as its header, a line
  holding only `---`, then the body:

      %{
        id: "inventory.adjustments.create",
        kind: :task,
        title: "Record a stock adjustment",
        summary: "Increase or decrease stock on hand, with a reason.",
        page: "/inventory/adjustments",
        module: "inventory",
        requires: ["inventory.create", "inventory.full"],
        keywords: ["write off", "damaged stock"],
        questions: ["How do I write off damaged stock?"],
        related: ["inventory.adjustments.approve"]
      }
      ---
      1. Open **Inventory → Adjustments & Counts**.
      ...

  The header may hold only plain values (strings, atoms, numbers, lists,
  maps): it is never run as code, so an article can't execute anything.

  Articles can also be written in the drawer, by the people who look after
  them (`Ria.Admin`); the host keeps those (`c:Ria.Host.articles/1`).
  `cast/1` builds one from a form's or an API's input, and `to_markdown/1`
  gives any article back as a file.

  Fields:

    * `:id` (required): lower-case words joined by `.`, `-` or `_`.
    * `:kind` (required): `:task` (how to do something), `:page` (what a
      screen shows) or `:concept` (what a term means in the system).
    * `:title`, `:summary` (required): one line each; the summary is what a
      user without access still sees.
    * `:page`: the route the article is about, as the router writes it
      (`"/inventory/counts/:id"`). Required for tasks and pages.
    * `:module`: the licensed module it belongs to, or `nil` for core pages.
    * `:requires`: permissions, any one of which allows the action. Empty
      means anyone who can open the page.
    * `:audience`: `:tenant` (default) or `:platform`.
    * `:keywords`, `:questions`: words and questions users would type; they
      drive search.
    * `:related`: ids of other articles.
    * `:draft`: `true` for an article that isn't ready: it is listed for the
      people who look after the articles, but never searched or shown.
      Default `false`.
  """

  @enforce_keys [:id, :kind, :title, :summary, :body]
  defstruct [
    :id,
    :kind,
    :title,
    :summary,
    :page,
    :module,
    :body,
    :source,
    requires: [],
    audience: :tenant,
    keywords: [],
    questions: [],
    related: [],
    draft: false
  ]

  @type kind :: :task | :page | :concept
  @type audience :: :tenant | :platform

  @type t :: %__MODULE__{
          id: String.t(),
          kind: kind(),
          title: String.t(),
          summary: String.t(),
          page: String.t() | nil,
          module: String.t() | nil,
          body: String.t(),
          source: Path.t() | nil,
          requires: [String.t()],
          audience: audience(),
          keywords: [String.t()],
          questions: [String.t()],
          related: [String.t()],
          draft: boolean()
        }

  @type error ::
          :no_separator
          | :blank_body
          | {:header, :syntax | :not_a_map | :not_literal}
          | {:missing, [atom()]}
          | {:unknown, [atom()]}
          | {:invalid, atom()}

  @typedoc "A problem with one field of `cast/1`'s input, worded for a form."
  @type field_error :: {atom(), String.t()}

  @kinds [:task, :page, :concept]
  @audiences [:tenant, :platform]
  @needs_page [:task, :page]
  @required [:id, :kind, :title, :summary]
  @text_fields [:title, :summary]
  @list_fields [:requires, :keywords, :questions, :related]
  @known [:id, :kind, :page, :module, :audience, :draft | @text_fields ++ @list_fields]
  @id_format ~r/\A[a-z0-9]+(?:[._-][a-z0-9]+)*\z/

  # What `cast/1` accepts from outside: generous for help, small enough that
  # nobody fills the host's storage through a form.
  @max %{title: 200, summary: 500, page: 300, module: 100, body: 50_000, item: 300, items: 50}

  @doc """
  Every kind of article.

      iex> Ria.Article.kinds()
      [:task, :page, :concept]
  """
  @spec kinds() :: [kind()]
  def kinds, do: @kinds

  @doc """
  Every audience: `:tenant`, the companies using the system, and
  `:platform`, the people who run it.

      iex> Ria.Article.audiences()
      [:tenant, :platform]
  """
  @spec audiences() :: [audience()]
  def audiences, do: @audiences

  @doc """
  Reads an article from its file content. `source` (the file path) is kept on
  the article for error messages.

      iex> {:ok, article} = Ria.Article.parse(~s(%{id: "sod", kind: :concept, title: "SoD", summary: "Split duties."}\\n---\\nWhy duties are split.))
      iex> {article.id, article.kind, article.body}
      {"sod", :concept, "Why duties are split."}
  """
  @spec parse(String.t(), Path.t() | nil) :: {:ok, t()} | {:error, error()}
  def parse(content, source \\ nil) when is_binary(content) do
    with {:ok, header, body} <- split(String.replace(content, "\r\n", "\n")),
         {:ok, attrs} <- read_header(header),
         :ok <- check_fields(attrs),
         :ok <- check_body(body) do
      {:ok, struct!(__MODULE__, attrs |> Map.put(:body, body) |> Map.put(:source, source))}
    end
  end

  @doc """
  Builds an article from outside input: a form's or an API's params, with
  string or atom keys. Keys it doesn't know are ignored.

  Lists may come as lists or as text: `questions` one a line, `requires`,
  `keywords` and `related` separated by commas or lines. `kind` and
  `audience` may be strings, and `draft` `"true"` or `"false"`.

  Returns every problem at once, as `{field, message}` pairs, so a form can
  show each beside its field.

      iex> {:ok, article} = Ria.Article.cast(%{"id" => "returns", "kind" => "concept", "title" => "Returns", "summary" => "Goods sent back.", "keywords" => "refund, credit note", "body" => "A return..."})
      iex> {article.kind, article.keywords}
      {:concept, ["refund", "credit note"]}

      iex> Ria.Article.cast(%{"id" => "returns", "kind" => "task", "title" => " ", "summary" => "Goods sent back.", "body" => "..."})
      {:error, [title: "can't be blank", page: "is needed for a task or a page"]}
  """
  @spec cast(map()) :: {:ok, t()} | {:error, [field_error()]}
  def cast(params) when is_map(params) do
    params = Map.new(params, fn {key, value} -> {to_string(key), value} end)

    attrs = %{
      id: text(params["id"]),
      kind: choice(params["kind"], @kinds),
      title: text(params["title"]),
      summary: text(params["summary"]),
      page: text(params["page"]),
      module: text(params["module"]),
      audience: choice(params["audience"] || "tenant", @audiences),
      requires: items(params["requires"], ~r/[,\n]/),
      keywords: items(params["keywords"], ~r/[,\n]/),
      questions: items(params["questions"], ~r/\n/),
      related: items(params["related"], ~r/[,\n]/),
      body: body(params["body"]),
      draft: params["draft"] in [true, "true"]
    }

    case cast_errors(attrs) do
      [] -> {:ok, struct!(__MODULE__, attrs)}
      errors -> {:error, errors}
    end
  end

  @doc """
  The article as a file, in the format `parse/2` reads: what `cast/1` built,
  or a host keeps, can be moved into a compiled pack (`Ria.Knowledge`) or
  another host. Fields left at their defaults are left out.

      iex> article = %Ria.Article{id: "sod", kind: :concept, title: "SoD", summary: "Split duties.", body: "Why duties are split."}
      iex> Ria.Article.to_markdown(article)
      ~s(%{\\n  id: "sod",\\n  kind: :concept,\\n  title: "SoD",\\n  summary: "Split duties."\\n}\\n---\\nWhy duties are split.\\n)
  """
  @spec to_markdown(t()) :: String.t()
  def to_markdown(%__MODULE__{} = article) do
    header =
      [
        id: article.id,
        kind: article.kind,
        title: article.title,
        summary: article.summary,
        page: article.page,
        module: article.module,
        audience: article.audience,
        requires: article.requires,
        keywords: article.keywords,
        questions: article.questions,
        related: article.related,
        draft: article.draft
      ]
      |> Enum.reject(fn {field, value} -> default?(field, value) end)
      |> Enum.map_join(",\n", fn {field, value} -> "  #{field}: #{literal(value)}" end)

    "%{\n" <> header <> "\n}\n---\n" <> article.body <> "\n"
  end

  @doc """
  An id for an article titled `title`: its words in lower case, joined by
  hyphens, with accents taken off.

      iex> Ria.Article.slug("Write off damaged stock!")
      "write-off-damaged-stock"
      iex> Ria.Article.slug("Écritures de clôture")
      "ecritures-de-cloture"
      iex> Ria.Article.slug("???")
      "article"
  """
  @spec slug(String.t()) :: String.t()
  def slug(title) when is_binary(title) do
    slug =
      title
      |> String.normalize(:nfd)
      |> String.replace(~r/\p{Mn}/u, "")
      |> String.downcase()
      |> String.replace(~r/[^a-z0-9]+/, "-")
      |> String.trim("-")
      |> String.slice(0, 60)
      |> String.trim("-")

    if slug == "", do: "article", else: slug
  end

  # -- Reading a file --

  defp split(content) do
    case String.split(content, ~r/^---[ \t]*$/m, parts: 2) do
      [header, body] -> {:ok, header, String.trim(body)}
      [_] -> {:error, :no_separator}
    end
  end

  # Only a literal map is accepted, so evaluating it can't run anything.
  defp read_header(header) do
    case Code.string_to_quoted(header) do
      {:ok, {:%{}, _, _} = quoted} ->
        if Macro.quoted_literal?(quoted) do
          {map, _binding} = Code.eval_quoted(quoted)
          {:ok, map}
        else
          {:error, {:header, :not_literal}}
        end

      {:ok, _other} ->
        {:error, {:header, :not_a_map}}

      {:error, _reason} ->
        {:error, {:header, :syntax}}
    end
  end

  defp check_fields(attrs) do
    with :ok <- check_unknown(attrs),
         :ok <- check_missing(attrs),
         :ok <- check_values(attrs) do
      check_page_present(attrs)
    end
  end

  defp check_unknown(attrs) do
    case attrs |> Map.keys() |> Enum.reject(&(&1 in @known)) |> Enum.sort() do
      [] -> :ok
      unknown -> {:error, {:unknown, unknown}}
    end
  end

  defp check_missing(attrs) do
    case Enum.reject(@required, &Map.has_key?(attrs, &1)) do
      [] -> :ok
      missing -> {:error, {:missing, missing}}
    end
  end

  defp check_values(attrs) do
    attrs
    |> Enum.sort()
    |> Enum.find_value(:ok, fn {field, value} ->
      if valid?(field, value), do: nil, else: {:error, {:invalid, field}}
    end)
  end

  defp check_page_present(%{kind: kind} = attrs) when kind in @needs_page do
    if Map.has_key?(attrs, :page), do: :ok, else: {:error, {:missing, [:page]}}
  end

  defp check_page_present(_attrs), do: :ok

  defp check_body(""), do: {:error, :blank_body}
  defp check_body(_body), do: :ok

  defp valid?(:id, value), do: is_binary(value) and Regex.match?(@id_format, value)
  defp valid?(:kind, value), do: value in @kinds
  defp valid?(:audience, value), do: value in @audiences
  defp valid?(:page, value), do: text?(value) and String.starts_with?(value, "/")
  defp valid?(:module, value), do: is_nil(value) or text?(value)
  defp valid?(:draft, value), do: is_boolean(value)
  defp valid?(field, value) when field in @text_fields, do: text?(value)
  defp valid?(field, value) when field in @list_fields, do: text_list?(value)

  defp text?(value), do: is_binary(value) and String.trim(value) != ""

  defp text_list?(value), do: is_list(value) and Enum.all?(value, &text?/1)

  # -- Outside input --

  defp text(value) when is_binary(value) do
    case String.trim(value) do
      "" -> nil
      text -> text
    end
  end

  defp text(_value), do: nil

  # Only the values given; anything else is left `:invalid` for the errors.
  defp choice(value, allowed) when is_atom(value),
    do: if(value in allowed, do: value, else: :invalid)

  defp choice(value, allowed) when is_binary(value),
    do: Enum.find(allowed, :invalid, &(Atom.to_string(&1) == String.trim(value)))

  defp choice(_value, _allowed), do: :invalid

  defp items(nil, _separator), do: []
  defp items(text, separator) when is_binary(text), do: text |> String.split(separator) |> items()
  defp items(list, _separator) when is_list(list), do: items(list)
  defp items(_other, _separator), do: :invalid

  defp items(list) do
    if Enum.all?(list, &is_binary/1),
      do: list |> Enum.map(&String.trim/1) |> Enum.reject(&(&1 == "")) |> Enum.uniq(),
      else: :invalid
  end

  defp body(value) when is_binary(value),
    do: value |> String.replace("\r\n", "\n") |> String.trim()

  defp body(_value), do: ""

  defp cast_errors(attrs) do
    Enum.flat_map(
      [:id, :kind, :title, :summary, :page, :module, :audience] ++ @list_fields ++ [:body],
      &cast_error(&1, attrs)
    )
  end

  defp cast_error(:id, %{id: nil}), do: [id: "can't be blank"]

  defp cast_error(:id, %{id: id}) do
    if Regex.match?(@id_format, id),
      do: [],
      else: [id: "use lower-case letters and digits, with . - or _ between words"]
  end

  defp cast_error(:kind, %{kind: :invalid}), do: [kind: "must be task, page or concept"]
  defp cast_error(:audience, %{audience: :invalid}), do: [audience: "must be tenant or platform"]

  defp cast_error(field, attrs) when field in [:title, :summary],
    do: required_text(field, attrs[field])

  defp cast_error(:page, %{page: nil, kind: kind}) when kind in @needs_page,
    do: [page: "is needed for a task or a page"]

  defp cast_error(:page, %{page: page}) when is_binary(page) do
    cond do
      not String.starts_with?(page, "/") -> [page: "must be a route, such as /stock/adjustments"]
      String.length(page) > @max.page -> [page: too_long(@max.page)]
      true -> []
    end
  end

  defp cast_error(:module, %{module: module}) when is_binary(module),
    do: if(String.length(module) > @max.module, do: [module: too_long(@max.module)], else: [])

  defp cast_error(field, attrs) when field in @list_fields, do: list_error(field, attrs[field])
  defp cast_error(:body, %{body: ""}), do: [body: "can't be blank"]

  defp cast_error(:body, %{body: body}),
    do: if(String.length(body) > @max.body, do: [body: too_long(@max.body)], else: [])

  defp cast_error(_field, _attrs), do: []

  defp required_text(field, nil), do: [{field, "can't be blank"}]

  defp required_text(field, text) do
    if String.length(text) > @max[field], do: [{field, too_long(@max[field])}], else: []
  end

  defp list_error(field, :invalid), do: [{field, "must be a list of text"}]

  defp list_error(field, items) do
    cond do
      length(items) > @max.items -> [{field, "may hold at most #{@max.items}"}]
      Enum.any?(items, &(String.length(&1) > @max.item)) -> [{field, too_long(@max.item)}]
      true -> []
    end
  end

  defp too_long(max), do: "must be at most #{max} characters"

  # -- Writing a file --

  defp default?(field, nil) when field in [:page, :module], do: true
  defp default?(:audience, :tenant), do: true
  defp default?(:draft, false), do: true
  defp default?(field, []) when field in @list_fields, do: true
  defp default?(_field, _value), do: false

  defp literal(value), do: inspect(value, limit: :infinity, printable_limit: :infinity)
end
