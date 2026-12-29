defmodule Ria.EventTest do
  use ExUnit.Case, async: true
  doctest Ria.Event

  alias Ria.Event

  test "a question's event keeps a short question, its rules and its page, with the time" do
    event =
      Event.question(:code, :blocked, String.duplicate("x", 600),
        rules: ["sql_injection"],
        page: "/a"
      )

    assert %Event{kind: :code, action: :blocked, rules: ["sql_injection"], page: "/a"} = event
    assert String.length(event.question) == 500
    assert %DateTime{} = event.at
  end

  test "a change's event is recorded, with its details" do
    assert %Event{kind: :key_removed, action: :recorded, details: %{}, at: %DateTime{}} =
             Event.change(:key_removed, %{})
  end

  test "only questions count towards a lockout" do
    assert :locked_out not in Event.question_kinds()
    assert Enum.all?(Event.question_kinds(), &(&1 in Event.kinds()))
  end
end
