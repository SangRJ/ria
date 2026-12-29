defmodule Ria.Ecto.TurnTest do
  use ExUnit.Case, async: true
  doctest Ria.Ecto.Turn

  alias Ria.Ecto.Turn
  alias Ria.TestChatTurn

  @turn %Ria.Turn{
    question: "How do I write off damaged stock?",
    page: "/stock/adjustments",
    conversation_id: "4e3a2c1b-0000-4000-8000-000000000001",
    mode: :ai,
    answer: "Open Adjustments.",
    sources: ["stock.write-off"],
    gap: false,
    model: "fake",
    usage: %{input: 120, output: 30},
    latency_ms: 850
  }

  describe "turn_fields/0" do
    test "gives the host's schema Ria's fields, beside its own" do
      fields = TestChatTurn.__schema__(:fields)

      for field <- [:conversation_id, :question, :mode, :reason, :sources, :rating, :rated_at] do
        assert field in fields
      end

      assert :user_id in fields
      assert Ecto.Enum.values(TestChatTurn, :mode) == Ria.Answer.modes()
      assert Ecto.Enum.values(TestChatTurn, :reason) == Ria.Answer.reasons()
    end
  end

  describe "changeset/2" do
    test "keeps a turn, its token counts and conversation" do
      changeset = Turn.changeset(%TestChatTurn{user_id: "u-1"}, @turn)

      assert changeset.valid?
      row = Ecto.Changeset.apply_changes(changeset)

      assert %TestChatTurn{
               user_id: "u-1",
               conversation_id: "4e3a2c1b-0000-4000-8000-000000000001",
               mode: :ai,
               sources: ["stock.write-off"],
               model: "fake",
               input_tokens: 120,
               output_tokens: 30,
               latency_ms: 850
             } = row
    end

    test "keeps a turn with no model, usage or conversation" do
      turn = %{
        @turn
        | mode: :articles_only,
          reason: :off,
          model: nil,
          usage: nil,
          conversation_id: nil
      }

      changeset = Turn.changeset(%TestChatTurn{}, turn)

      assert changeset.valid?

      assert %TestChatTurn{input_tokens: nil, reason: :off} =
               Ecto.Changeset.apply_changes(changeset)
    end

    test "needs a question and a mode, and a time that isn't negative" do
      refute Turn.changeset(%TestChatTurn{}, %{@turn | question: nil}).valid?
      refute Turn.changeset(%TestChatTurn{}, %{@turn | mode: nil}).valid?
      refute Turn.changeset(%TestChatTurn{}, %{@turn | latency_ms: -1}).valid?
    end

    test "names the table's check constraint" do
      assert [%{constraint: "ria_chat_turns_values_in_range"}] =
               Turn.changeset(%TestChatTurn{}, @turn).constraints
    end
  end

  describe "rating_changeset/3" do
    test "keeps a thumbs up or down, when, and what was wrong, trimmed" do
      changeset = Turn.rating_changeset(%TestChatTurn{}, -1, "  It named the wrong page ")

      assert changeset.valid?
      assert Ecto.Changeset.get_change(changeset, :comment) == "It named the wrong page"
      assert %DateTime{} = Ecto.Changeset.get_change(changeset, :rated_at)
      assert Turn.rating_changeset(%TestChatTurn{}, 1).valid?
    end

    test "only up or down, and a comment of reasonable length" do
      refute Turn.rating_changeset(%TestChatTurn{}, 0).valid?
      refute Turn.rating_changeset(%TestChatTurn{}, 1, String.duplicate("a", 1_001)).valid?
    end
  end

  describe "queries" do
    test "model answers since a time count the model's answers and its failures" do
      since = ~U[2026-12-04 10:00:00Z]
      query = Turn.model_answers_since(TestChatTurn, since)

      assert inspect(query) =~ "t0.inserted_at > ^~U[2026-12-04 10:00:00Z]"

      assert inspect(query) =~
               "not is_nil(t0.model) or t0.reason in ^[:quota, :timeout, :unavailable, :error]"
    end

    test "unanswered: the questions no article answered, the same ones counted together" do
      query = Turn.unanswered(TestChatTurn, ~U[2026-11-29 00:00:00Z])
      text = inspect(query)

      assert text =~ "t0.gap == true and t0.inserted_at > ^~U[2026-11-29 00:00:00Z]"
      assert text =~ ~s{group_by: [fragment("lower(?)", t0.question), t0.page]}
      assert text =~ "order_by: [desc: count(), desc: max(t0.inserted_at)]"
      assert text =~ "count: count()"
      assert text =~ "limit: ^50"
      assert inspect(Turn.unanswered(TestChatTurn, ~U[2026-11-29 00:00:00Z], 10)) =~ "limit: ^10"
    end

    test "disliked: the answers rated thumbs down, newest first" do
      text = inspect(Turn.disliked(TestChatTurn, ~U[2026-11-29 00:00:00Z]))

      assert text =~ "t0.rating == -1 and t0.rated_at > ^~U[2026-11-29 00:00:00Z]"
      assert text =~ "order_by: [desc: t0.rated_at]"
      assert text =~ "comment: t0.comment"
    end

    test "older than a time are the ones to delete" do
      query = Turn.older_than(TestChatTurn, ~U[2026-09-06 00:00:00Z])
      assert inspect(query) =~ "t0.inserted_at < ^~U[2026-09-06 00:00:00Z]"
    end
  end
end
