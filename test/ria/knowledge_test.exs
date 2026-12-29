defmodule Ria.KnowledgeTest do
  use ExUnit.Case, async: true

  alias Ria.Knowledge

  defmodule Pack do
    use Ria.Knowledge, from: "test/fixtures/articles"
  end

  defp write_article!(dir, name, id, extra \\ "") do
    path = Path.join(dir, name)
    File.mkdir_p!(Path.dirname(path))

    File.write!(
      path,
      ~s(%{id: "#{id}", kind: :concept, title: "T", summary: "S"#{extra}}\n---\nBody.\n)
    )

    path
  end

  describe "use Ria.Knowledge" do
    test "compiles every article in the folder, sorted by id" do
      assert Enum.map(Pack.articles(), & &1.id) == ["inventory.adjustments.create", "sod"]
    end

    test "finds an article by id" do
      assert %Ria.Article{title: "Segregation of duties"} = Pack.article("sod")
      assert Pack.article("nope") == nil
    end

    test "builds the search index when it compiles" do
      assert [{"inventory.adjustments.create", _score} | _] =
               Ria.Search.search(Pack.index(), "write off damaged stock")
    end

    @tag :tmp_dir
    test "an empty folder compiles to an empty pack with no warnings", %{tmp_dir: dir} do
      {[{module, _}], diagnostics} = Code.with_diagnostics(fn -> compile_pack(dir) end)

      assert diagnostics == []
      assert module.articles() == []
      assert module.article("anything") == nil
    end

    @tag :tmp_dir
    test "lists a draft but leaves it out of the index", %{tmp_dir: dir} do
      write_article!(dir, "a.md", "a", ~s(, keywords: ["pallet deposit"]))
      write_article!(dir, "b.md", "b", ~s(, keywords: ["pallet deposit"], draft: true))
      [{module, _}] = compile_pack(dir)

      assert Enum.map(module.articles(), & &1.id) == ["a", "b"]
      assert [{"a", _score}] = Ria.Search.search(module.index(), "pallet deposit")
    end

    test "doesn't ask to recompile while the files are unchanged" do
      refute Pack.__mix_recompile__?()
    end

    @tag :tmp_dir
    test "asks to recompile when an article is added", %{tmp_dir: dir} do
      write_article!(dir, "a.md", "a")
      [{module, _}] = compile_pack(dir)
      refute module.__mix_recompile__?()

      write_article!(dir, "b.md", "b")
      assert module.__mix_recompile__?()
    end

    @tag :tmp_dir
    test "stops compilation with every problem listed", %{tmp_dir: dir} do
      write_article!(dir, "a.md", "a", ", related: [\"missing\"]")
      File.write!(Path.join(dir, "broken.md"), "no header at all")

      error = assert_raise CompileError, fn -> compile_pack(dir) end
      assert error.description =~ "broken.md: no line holding only ---"
      assert error.description =~ ~s(a.md: related ids not found: "missing")
    end
  end

  describe "load/1" do
    @tag :tmp_dir
    test "loads articles from nested folders", %{tmp_dir: dir} do
      write_article!(dir, "z/b.md", "b")
      write_article!(dir, "a.md", "a")
      File.write!(Path.join(dir, "notes.txt"), "not an article")

      assert {:ok, articles} = Knowledge.load(dir)
      assert Enum.map(articles, & &1.id) == ["a", "b"]
    end

    @tag :tmp_dir
    test "an empty folder has no articles", %{tmp_dir: dir} do
      assert Knowledge.load(dir) == {:ok, []}
    end

    test "a missing folder is an error, not an empty pack" do
      assert Knowledge.load("test/fixtures/nope") ==
               {:error, [{"test/fixtures/nope", :no_directory}]}
    end

    @tag :tmp_dir
    test "reports every broken file", %{tmp_dir: dir} do
      bad = Path.join(dir, "bad.md")
      worse = Path.join(dir, "worse.md")
      File.write!(bad, "%{id: \"a\"}\n---\nBody.")
      File.write!(worse, "nothing")

      assert {:error, problems} = Knowledge.load(dir)

      assert Enum.sort(problems) == [
               {bad, {:missing, [:kind, :title, :summary]}},
               {worse, :no_separator}
             ]
    end

    @tag :tmp_dir
    test "reports a repeated id", %{tmp_dir: dir} do
      write_article!(dir, "a.md", "same")
      second = write_article!(dir, "b.md", "same")

      assert Knowledge.load(dir) == {:error, [{second, {:duplicate_id, "same"}}]}
    end

    @tag :tmp_dir
    test "reports related ids that don't exist", %{tmp_dir: dir} do
      write_article!(dir, "a.md", "a", ", related: [\"b\"]")
      c = write_article!(dir, "c.md", "c", ", related: [\"a\", \"x\", \"y\"]")
      write_article!(dir, "b.md", "b")

      assert Knowledge.load(dir) == {:error, [{c, {:unknown_related, ["x", "y"]}}]}
    end
  end

  describe "check/2" do
    setup do
      %{articles: Pack.articles()}
    end

    test "finds nothing wrong when the host has everything", %{articles: articles} do
      assert Knowledge.check(articles,
               permissions: ["inventory.create", "inventory.full"],
               modules: ["inventory"],
               pages: ["/inventory/adjustments"]
             ) == []
    end

    test "reports permissions, modules and pages the host doesn't have", %{articles: articles} do
      source = Pack.article("inventory.adjustments.create").source

      assert Knowledge.check(articles,
               permissions: ["inventory.create"],
               modules: ["accounting"],
               pages: ["/inventory/items"]
             ) == [
               {source, {:unknown_permissions, ["inventory.full"]}},
               {source, {:unknown_module, "inventory"}},
               {source, {:unknown_page, "/inventory/adjustments"}}
             ]
    end

    test "runs only the checks it's given options for", %{articles: articles} do
      assert Knowledge.check(articles, []) == []
    end
  end

  describe "uncovered/2" do
    test "lists the pages no article is about" do
      pages = ["/inventory/items", "/inventory/adjustments", "/dashboard", "/dashboard"]
      assert Knowledge.uncovered(Pack.articles(), pages) == ["/dashboard", "/inventory/items"]
    end
  end

  describe "format_problems/1" do
    test "explains each problem on its own line" do
      message =
        Knowledge.format_problems([
          {"priv/a.md", {:header, :not_literal}},
          {nil, {:unknown_page, "/x"}}
        ])

      assert message ==
               """
               help articles have problems:
                 priv/a.md: the header may hold only plain values (no function calls, variables or interpolation)
                 (no file): no route "/x"\
               """
    end
  end

  defp compile_pack(dir) do
    name = "Ria.KnowledgeTest.Tmp#{System.unique_integer([:positive])}"

    Code.compile_string("""
    defmodule #{name} do
      use Ria.Knowledge, from: #{inspect(dir)}
    end
    """)
  end
end
