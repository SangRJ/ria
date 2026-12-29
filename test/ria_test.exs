defmodule RiaTest do
  use ExUnit.Case, async: true
  doctest Ria

  test "the assistant is called R.I.A unless a host says otherwise" do
    assert Ria.default_name() == "R.I.A"
    assert Ria.full_name() == "Realtime Intelligent Assistant"
  end

  describe "rate/5" do
    test "hands the host a thumbs up, or a thumbs down and what was wrong, trimmed" do
      scope = %{test: self()}

      assert Ria.rate(Ria.TestHost, scope, "turn-1", 1) == :ok
      assert_received {:rated, "turn-1", 1, nil}

      assert Ria.rate(Ria.TestHost, scope, "turn-1", -1, "  It named the wrong page ") == :ok
      assert_received {:rated, "turn-1", -1, "It named the wrong page"}

      assert Ria.rate(Ria.TestHost, scope, "turn-1", -1, "   ") == :ok
      assert_received {:rated, "turn-1", -1, nil}
    end

    test "refuses another rating, or a comment too long to keep, before the host sees it" do
      scope = %{test: self()}

      assert Ria.rate(Ria.TestHost, scope, "turn-1", 5) == {:error, :invalid}
      assert Ria.rate(Ria.TestHost, scope, 7, 1) == {:error, :invalid}

      assert Ria.rate(Ria.TestHost, scope, "turn-1", -1, String.duplicate("a", 1_001)) ==
               {:error, :invalid}

      refute_received {:rated, _turn, _rating, _comment}
    end

    test "says when the host keeps no ratings, and passes on its own errors" do
      assert Ria.rate(Ria.TestBareHost, %{test: self()}, "turn-1", 1) == {:error, :unsupported}

      assert Ria.rate(Ria.TestHost, %{test: self(), put_result: {:error, :not_found}}, "t", 1) ==
               {:error, :not_found}

      assert Ria.rate(Ria.TestHost, %{test: self(), put_result: {:ok, :rated}}, "t", 1) == :ok
    end
  end
end
