defmodule Ria.AnswerTest do
  use ExUnit.Case, async: true
  doctest Ria.Answer

  test "a failed reason is a reason" do
    assert Enum.all?(Ria.Answer.failed_reasons(), &(&1 in Ria.Answer.reasons()))
  end
end
