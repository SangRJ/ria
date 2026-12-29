defmodule Ria.ModelTest do
  use ExUnit.Case, async: true
  doctest Ria.Model

  alias Ria.Model.Fake

  describe "check/1" do
    test "a model that answers works, even when a thinking model writes nothing" do
      assert {:ok, ms} = Ria.Model.check({Fake, reply: "ready", notify: self()})
      assert is_integer(ms) and ms >= 0
      assert_received {Fake, [%{role: :user, content: "Reply with one word: ready."}]}

      assert {:ok, _ms} = Ria.Model.check({Fake, error: :empty_reply})
    end

    test "gives the reason a model fails" do
      assert Ria.Model.check({Fake, error: :unauthorized}) == {:error, :unauthorized}
      assert Ria.Model.check({Fake, error: :private_address}) == {:error, :private_address}
    end

    test "asks for a short reply" do
      test = self()

      Req.Test.stub(__MODULE__, fn conn ->
        {:ok, body, conn} = Plug.Conn.read_body(conn)
        send(test, {:max_tokens, JSON.decode!(body)["max_tokens"]})
        Req.Test.json(conn, %{"choices" => [%{"message" => %{"content" => "ready"}}]})
      end)

      spec =
        {Ria.Model.OpenAICompatible,
         base_url: "http://model.test/v1", model: "m", req_options: [plug: {Req.Test, __MODULE__}]}

      assert {:ok, _ms} = Ria.Model.check(spec)
      assert_received {:max_tokens, 64}
    end
  end
end
