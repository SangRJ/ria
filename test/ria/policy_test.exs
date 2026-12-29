defmodule Ria.PolicyTest do
  use ExUnit.Case, async: true

  alias Ria.Page
  alias Ria.Policy

  doctest Ria.Policy

  describe "check_question/2" do
    test "trims the question and refuses a blank or missing one" do
      assert Policy.check_question("  How?  ") == {:ok, "How?"}
      assert Policy.check_question(" \n ") == {:error, :blank}
      assert Policy.check_question(nil) == {:error, :blank}
    end

    test "refuses one longer than the limit, counted in characters" do
      assert Policy.check_question(String.duplicate("é", 2_000)) ==
               {:ok, String.duplicate("é", 2_000)}

      assert Policy.check_question(String.duplicate("a", 2_001)) == {:error, :too_long}
      assert Policy.check_question("abcdef", max_question: 5) == {:error, :too_long}
    end
  end

  describe "check_history/2" do
    test "allows up to the limit of turns" do
      assert Policy.check_history(List.duplicate(%{}, 19)) == :ok
      assert Policy.check_history(List.duplicate(%{}, 20)) == {:error, :conversation_full}
      assert Policy.check_history([%{}], max_turns: 1) == {:error, :conversation_full}
    end
  end

  describe "split_sources/1" do
    test "reads the ways models write the line" do
      for line <- [
            "Sources: a.b, c-d",
            "Source: a.b c-d",
            "- Sources: [a.b], [c-d]",
            "*Sources*: `a.b`; `c-d`",
            "> SOURCES: a.b and c-d",
            "### Sources: a.b,c-d."
          ] do
        assert {"Answer.", ids} = Policy.split_sources("Answer.\n" <> line)
        assert ids -- ["and"] == ["a.b", "c-d"], line
      end
    end

    test "takes the last such line and leaves the rest of the answer as it was" do
      text = "Sources: early\nStep one.\n\nStep two.\r\nSources: late"
      assert Policy.split_sources(text) == {"Sources: early\nStep one.\n\nStep two.", ["late"]}
    end

    test "an empty line, or none, means no sources" do
      assert Policy.split_sources("A.\nSources:") == {"A.", []}
      assert Policy.split_sources("A.\nSources: None.") == {"A.", []}
    end

    test "a line that only mentions sources is part of the answer" do
      text = "Sources of stock: transfers and purchases."
      assert Policy.split_sources(text) == {text, nil}
    end
  end

  describe "filter_links/2" do
    @pages [%Page{path: "/stock", label: "Stock"}, %Page{path: "/counts/:id", label: "Count"}]

    test "keeps links to the user's pages, with a title or a query" do
      text = ~s|[Stock](/stock "Stock") and [Count](/counts/7?tab=lines#top)|
      assert Policy.filter_links(text, @pages) == text
    end

    test "turns every other link, and images, into their text" do
      text =
        "[a](/journals) [b](https://evil.example) [c](//evil.example/stock) " <>
          "[d](javascript:alert(1)) [e](stock) ![f](/stock)"

      assert Policy.filter_links(text, @pages) == "a b c d e f"
    end

    test "removes autolinks and link definitions" do
      text = "See <https://evil.example> or <mailto:a@b.c>.\n[1]: https://evil.example\nEnd."
      assert Policy.filter_links(text, @pages) == "See  or .\n\nEnd."
    end
  end
end
