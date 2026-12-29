defmodule Ria.TurnTest do
  use ExUnit.Case, async: true
  doctest Ria.Turn

  test "each new conversation gets an id of its own" do
    ids = for _n <- 1..1_000, do: Ria.Turn.new_conversation_id()
    assert ids |> Enum.uniq() |> length() == 1_000
    assert Enum.all?(ids, &match?({:ok, _uuid}, Ecto.UUID.cast(&1)))
  end
end
