defmodule Ria.Knowledge do
  @moduledoc """
  A host's help articles: loading, validating and checking them.

  A host compiles its articles into a module:

      defmodule App.Ria.Knowledge do
        use Ria.Knowledge, from: "priv/ria/articles"
      end

  Every `*.md` file under the folder (relative to the project root) is read
  when the module compiles. A broken article, a repeated id or a `related`
  id that doesn't exist stops compilation with a message naming the file.
  Adding, changing or removing an article recompiles the module.

  The module gets `articles/0` (sorted by id), `article/1` (by id, or
  `nil`) and `index/0`, the search index built when it compiles. Drafts
  (`draft: true`) are listed but left out of the index, so they are never
  searched.

  Articles written in the drawer join these at run time (`Ria.Library`).

  Host tests use `check/2` and `uncovered/2` to fail the build when articles
  name permissions, modules or pages the system doesn't have, or when a page
  has no article.
  """

  alias Ria.Article

  @type problem :: {Path.t() | nil, term()}

  defmacro __using__(opts) do
    from = Keyword.fetch!(opts, :from)

    quote bind_quoted: [from: from] do
      @ria_dir Path.expand(from)

      for file <- Ria.Knowledge.files(@ria_dir), do: @external_resource(file)

      @ria_digest Ria.Knowledge.digest(@ria_dir)
      @ria_articles Ria.Knowledge.load!(@ria_dir)
      @ria_index Ria.Search.index(Enum.reject(@ria_articles, & &1.draft))

      @doc "Every help article, sorted by id."
      @spec articles() :: [Ria.Article.t()]
      def articles, do: @ria_articles

      @doc "The search index over the articles (see `Ria.Search`)."
      @spec index() :: Ria.Search.t()
      def index, do: @ria_index

      @doc "The article with `id`, or `nil`."
      @spec article(String.t()) :: Ria.Article.t() | nil
      def article(id)

      # One clause per article (not a map lookup), so an empty pack compiles
      # without the type checker warning that the lookup always misses.
      for article <- @ria_articles do
        def article(unquote(article.id)), do: unquote(Macro.escape(article))
      end

      def article(_id), do: nil

      # Mix asks before compiling, when Ria.Knowledge may not be loaded yet
      # (as when a host swaps the dependency for its own copy): then rebuild.
      @doc false
      def __mix_recompile__? do
        not Code.ensure_loaded?(Ria.Knowledge) or
          Ria.Knowledge.digest(@ria_dir) != @ria_digest
      end
    end
  end

  @doc "The article files under `dir`, sorted."
  @spec files(Path.t()) :: [Path.t()]
  def files(dir), do: dir |> Path.join("**/*.md") |> Path.wildcard() |> Enum.sort()

  @doc """
  A fingerprint of the files under `dir` (names and contents), so a compiled
  pack knows when to rebuild.
  """
  @spec digest(Path.t()) :: binary()
  def digest(dir) do
    dir
    |> files()
    |> Enum.map(fn file -> [file, 0, File.read!(file), 0] end)
    |> :erlang.md5()
  end

  @doc """
  Loads and validates every article under `dir`. Returns all problems at
  once, each with the file it came from.
  """
  @spec load(Path.t()) :: {:ok, [Article.t()]} | {:error, [problem()]}
  def load(dir) do
    if File.dir?(dir) do
      {articles, problems} = dir |> files() |> Enum.map(&read/1) |> split_results()

      case problems ++ cross_check(articles) do
        [] -> {:ok, Enum.sort_by(articles, & &1.id)}
        problems -> {:error, problems}
      end
    else
      {:error, [{dir, :no_directory}]}
    end
  end

  @doc "Like `load/1`, raising a `CompileError` that lists every problem."
  @spec load!(Path.t()) :: [Article.t()]
  def load!(dir) do
    case load(dir) do
      {:ok, articles} -> articles
      {:error, problems} -> raise CompileError, description: format_problems(problems)
    end
  end

  @doc """
  Checks articles against what the host really has. Options (each optional;
  a check runs only when its option is given):

    * `:permissions`: every permission the host defines;
    * `:modules`: every module key;
    * `:pages`: every route path, as the router writes it.

  Returns the problems found, `[]` when there are none.
  """
  @spec check([Article.t()], keyword()) :: [problem()]
  def check(articles, opts) do
    permissions = opts[:permissions] && MapSet.new(opts[:permissions])
    modules = opts[:modules] && MapSet.new(opts[:modules])
    pages = opts[:pages] && MapSet.new(opts[:pages])

    Enum.flat_map(articles, fn article ->
      unknown_permissions(article, permissions) ++
        unknown_module(article, modules) ++ unknown_page(article, pages)
    end)
  end

  @doc "The `pages` that no article is about, sorted."
  @spec uncovered([Article.t()], [String.t()]) :: [String.t()]
  def uncovered(articles, pages) do
    covered = MapSet.new(articles, & &1.page)
    pages |> Enum.reject(&MapSet.member?(covered, &1)) |> Enum.uniq() |> Enum.sort()
  end

  @doc "Formats problems as one message, a line per problem."
  @spec format_problems([problem()]) :: String.t()
  def format_problems(problems) do
    lines =
      Enum.map(problems, fn {source, reason} -> "  #{show(source)}: #{describe(reason)}" end)

    Enum.join(["help articles have problems:" | lines], "\n")
  end

  defp read(file) do
    case File.read(file) do
      {:ok, content} ->
        case Article.parse(content, file) do
          {:ok, article} -> {:ok, article}
          {:error, reason} -> {:error, {file, reason}}
        end

      {:error, posix} ->
        {:error, {file, {:read, posix}}}
    end
  end

  defp split_results(results) do
    {oks, errors} = Enum.split_with(results, &match?({:ok, _}, &1))
    {Enum.map(oks, &elem(&1, 1)), Enum.map(errors, &elem(&1, 1))}
  end

  defp cross_check(articles) do
    ids = MapSet.new(articles, & &1.id)

    duplicates =
      articles
      |> Enum.group_by(& &1.id)
      |> Enum.flat_map(fn
        {_id, [_one]} -> []
        {id, [_first | rest]} -> Enum.map(rest, &{&1.source, {:duplicate_id, id}})
      end)

    missing_related =
      Enum.flat_map(articles, fn article ->
        case Enum.reject(article.related, &MapSet.member?(ids, &1)) do
          [] -> []
          missing -> [{article.source, {:unknown_related, missing}}]
        end
      end)

    duplicates ++ missing_related
  end

  defp unknown_permissions(_article, nil), do: []

  defp unknown_permissions(article, permissions) do
    case Enum.reject(article.requires, &MapSet.member?(permissions, &1)) do
      [] -> []
      unknown -> [{article.source, {:unknown_permissions, unknown}}]
    end
  end

  defp unknown_module(_article, nil), do: []
  defp unknown_module(%Article{module: nil}, _modules), do: []

  defp unknown_module(article, modules) do
    if MapSet.member?(modules, article.module),
      do: [],
      else: [{article.source, {:unknown_module, article.module}}]
  end

  defp unknown_page(_article, nil), do: []
  defp unknown_page(%Article{page: nil}, _pages), do: []

  defp unknown_page(article, pages) do
    if MapSet.member?(pages, article.page),
      do: [],
      else: [{article.source, {:unknown_page, article.page}}]
  end

  defp show(nil), do: "(no file)"
  defp show(source), do: Path.relative_to_cwd(source)

  defp describe(:no_directory), do: "no such directory"
  defp describe(:no_separator), do: "no line holding only --- between the header and the body"
  defp describe(:blank_body), do: "the body is empty"
  defp describe({:header, :syntax}), do: "the header is not valid Elixir"
  defp describe({:header, :not_a_map}), do: "the header must be a map, %{...}"

  defp describe({:header, :not_literal}),
    do: "the header may hold only plain values (no function calls, variables or interpolation)"

  defp describe({:missing, fields}), do: "missing #{list(fields)}"
  defp describe({:unknown, fields}), do: "unknown fields #{list(fields)}"
  defp describe({:invalid, field}), do: "invalid #{inspect(field)}"
  defp describe({:read, posix}), do: "can't read the file (#{posix})"
  defp describe({:duplicate_id, id}), do: "id #{inspect(id)} is used by more than one article"
  defp describe({:unknown_related, ids}), do: "related ids not found: #{list(ids)}"
  defp describe({:unknown_permissions, perms}), do: "unknown permissions: #{list(perms)}"
  defp describe({:unknown_module, module}), do: "unknown module #{inspect(module)}"
  defp describe({:unknown_page, page}), do: "no route #{inspect(page)}"

  defp list(items), do: Enum.map_join(items, ", ", &inspect/1)
end
