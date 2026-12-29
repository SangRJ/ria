defmodule Ria.TestHost do
  @moduledoc """
  A host for tests. The scope is a map that says what the user may do:

    * `:test` (required): the test's pid; every stored turn is sent to it as
      `{:stored, turn}`, and every save as `{:put_settings, settings}`,
      `{:put_article, article}`, `{:delete_article, id}` or
      `{:rated, turn_id, rating, comment}`;
    * `:permissions`: what they may do in their own branch;
    * `:elsewhere`: `%{permission => branches}` they may do it in instead;
    * `:modules`: the company's modules (default: stock and ledger);
    * `:audience`, `:pages`, `:model`, `:within_limits`, `:manages`;
    * `:store_result`: what `store_turn/2` returns (default `:ok`);
    * `:settings`, `:articles`: what the host has saved (default: none);
    * `:store`: an `Agent` holding `%{settings: ..., articles: [...]}`
      instead, which saves change (`start_store/1`);
    * `:put_result`: what every save returns instead of saving;
    * `:ai_answers_today`, `:unanswered`, `:disliked`, `:events`,
      `:flags_today`: what those return;
    * `:allow_private`: what `allow_private_addresses?/1` returns (default
      `true`, so tests never look a name up);
    * `:user`: who the person is in conversations with support (default
      `"me"`); conversations live in the `:store` agent.

  A `:manages` in the store wins over the scope's, so a test can take
  someone's areas away while their drawer is open.

  Every event is sent to the test as `{:event, event}`, and every chat
  change as `{:open_chat, conversation}`, `{:post_chat, id, message}` or
  `{:close_chat, id}`.

  It implements every optional callback; `Ria.TestBareHost` none.
  """

  alias Ria.Chat.Conversation

  @behaviour Ria.Host

  alias Ria.Page
  alias Ria.Principal

  @pages [
    %Page{path: "/stock/adjustments", label: "Adjustments", section: "Stock"},
    %Page{path: "/stock/counts/:id", label: "Stock Count", section: "Stock"}
  ]

  @doc "An agent for the scope's `:store`, holding `saved` (settings and articles)."
  def start_store(saved \\ []) do
    {:ok, store} =
      Agent.start_link(fn ->
        Map.merge(%{settings: nil, articles: [], chats: []}, Map.new(saved))
      end)

    store
  end

  @impl true
  def profile do
    {:ok, profile} =
      Ria.Profile.new(
        system_name: "TestERP",
        description: "A stock system for tests.",
        out_of_scope: ["General tax advice"],
        support: "Ask your administrator."
      )

    profile
  end

  @impl true
  def knowledge, do: Ria.TestPack

  @impl true
  def principal(scope) do
    %Principal{
      audience: Map.get(scope, :audience, :tenant),
      roles: ["Store Keeper"],
      branch: "Lusaka",
      branches: ["Ndola"],
      modules: Map.get(scope, :modules, ["stock", "ledger"]),
      access: ["Stock: view and create in Lusaka"],
      manages: manages(scope),
      private: scope
    }
  end

  @impl true
  def access(%Principal{private: scope} = principal, article) do
    permissions = Map.get(scope, :permissions, [])

    elsewhere =
      article.requires |> Enum.flat_map(&Map.get(Map.get(scope, :elsewhere, %{}), &1, []))

    cond do
      article.module != nil and article.module not in principal.modules ->
        {:denied, {:module_disabled, article.module}}

      article.requires == [] or Enum.any?(article.requires, &(&1 in permissions)) ->
        :ok

      elsewhere != [] ->
        {:switch_branch, elsewhere}

      true ->
        {:denied, {:missing, article.requires, ["Stock Manager"]}}
    end
  end

  @impl true
  def pages(%Principal{private: scope}), do: Map.get(scope, :pages, @pages)

  @impl true
  def model(%Principal{private: scope}), do: Map.get(scope, :model)

  @impl true
  def within_limits?(%Principal{private: scope}), do: Map.get(scope, :within_limits, true)

  @impl true
  def store_turn(%Principal{private: scope}, turn) do
    send(scope.test, {:stored, turn})
    Map.get(scope, :store_result, :ok)
  end

  # -- Optional: settings, written articles, insights --

  @impl true
  def settings(%Principal{private: scope}), do: read(scope, :settings, nil)

  @impl true
  def put_settings(%Principal{private: scope}, settings) do
    send(scope.test, {:put_settings, settings})
    write(scope, :settings, nil, fn _saved -> settings end)
  end

  @impl true
  def articles(%Principal{private: scope}), do: read(scope, :articles, [])

  @impl true
  def put_article(%Principal{private: scope}, article) do
    send(scope.test, {:put_article, article})

    write(scope, :articles, [], fn articles ->
      [article | Enum.reject(articles, &(&1.id == article.id))]
    end)
  end

  @impl true
  def delete_article(%Principal{private: scope}, id) do
    send(scope.test, {:delete_article, id})
    write(scope, :articles, [], fn articles -> Enum.reject(articles, &(&1.id == id)) end)
  end

  @impl true
  def ai_answers_today(%Principal{private: scope}), do: Map.get(scope, :ai_answers_today, 0)

  @impl true
  def unanswered(%Principal{private: scope}), do: Map.get(scope, :unanswered, [])

  @impl true
  def disliked(%Principal{private: scope}), do: Map.get(scope, :disliked, [])

  @impl true
  def rate_turn(%Principal{private: scope}, turn_id, rating, comment) do
    send(scope.test, {:rated, turn_id, rating, comment})
    Map.get(scope, :put_result, :ok)
  end

  @impl true
  def record_event(%Principal{private: scope}, event) do
    send(scope.test, {:event, event})
    Map.get(scope, :put_result, :ok)
  end

  @impl true
  def events(%Principal{private: scope}), do: Map.get(scope, :events, [])

  @impl true
  def flags_today(%Principal{private: scope}), do: Map.get(scope, :flags_today, 0)

  @impl true
  def allow_private_addresses?(%Principal{private: scope}),
    do: Map.get(scope, :allow_private, true)

  # -- Conversations with a person, kept in the store as {owner, conversation} --

  @impl true
  def open_chat(%Principal{private: scope}, conversation) do
    send(scope.test, {:open_chat, conversation})

    with :ok <- Map.get(scope, :put_result, :ok) do
      Agent.get_and_update(scope.store, fn state ->
        id = "chat-#{length(state.chats) + 1}"
        messages = Enum.map(conversation.messages, &%{&1 | conversation_id: id})
        kept = %{conversation | id: id, messages: messages, waiting: true, user: user(scope)}
        {{:ok, kept}, %{state | chats: state.chats ++ [{user(scope), kept}]}}
      end)
    end
  end

  @impl true
  def chats(%Principal{private: scope}, which) do
    chats = read(scope, :chats, [])

    case which do
      :own -> for {owner, chat} <- Enum.reverse(chats), owner == user(scope), do: chat
      :inbox -> chats |> Enum.map(&elem(&1, 1)) |> Enum.sort_by(&(not &1.waiting))
    end
  end

  @impl true
  def chat(%Principal{private: scope} = principal, id) do
    found = Enum.find(read(scope, :chats, []), fn {_owner, chat} -> chat.id == id end)

    case found do
      {owner, chat} ->
        if owner == user(scope) or Principal.manages?(principal, :support),
          do: {:ok, chat},
          else: {:error, :not_found}

      nil ->
        {:error, :not_found}
    end
  end

  @impl true
  def post_chat(%Principal{private: scope}, id, message) do
    send(scope.test, {:post_chat, id, message})

    message = %{
      message
      | id: "message-#{System.unique_integer([:positive])}",
        author: user(scope)
    }

    update_chat(scope, id, fn chat ->
      %{chat | messages: chat.messages ++ [message], waiting: message.from == :user}
    end)

    {:ok, message}
  end

  @impl true
  def close_chat(%Principal{private: scope}, id) do
    send(scope.test, {:close_chat, id})

    update_chat(scope, id, fn %Conversation{} = chat ->
      %{chat | status: :closed, waiting: false}
    end)
  end

  defp update_chat(scope, id, fun) do
    Agent.update(scope.store, fn state ->
      chats =
        Enum.map(state.chats, fn
          {owner, %{id: ^id} = chat} -> {owner, fun.(chat)}
          other -> other
        end)

      %{state | chats: chats}
    end)
  end

  defp user(scope), do: Map.get(scope, :user, "me")

  defp manages(%{store: store} = scope) do
    case Agent.get(store, &Map.fetch(&1, :manages)) do
      {:ok, manages} -> manages
      :error -> Map.get(scope, :manages, [])
    end
  end

  defp manages(scope), do: Map.get(scope, :manages, [])

  defp read(%{store: store}, key, default), do: Agent.get(store, &Map.get(&1, key, default))
  defp read(scope, key, default), do: Map.get(scope, key, default)

  defp write(%{put_result: result}, _key, _default, _fun), do: result

  defp write(%{store: store}, key, default, fun),
    do: Agent.update(store, &Map.put(&1, key, fun.(Map.get(&1, key, default))))

  defp write(_scope, _key, _default, _fun), do: :ok
end

defmodule Ria.TestBareHost do
  @moduledoc """
  A host with only the required callbacks, like `Ria.TestHost`'s: no model,
  settings, written articles or insights. The scope is `Ria.TestHost`'s.
  """

  @behaviour Ria.Host

  alias Ria.TestHost

  @impl true
  defdelegate profile(), to: TestHost

  @impl true
  defdelegate knowledge(), to: TestHost

  @impl true
  defdelegate principal(scope), to: TestHost

  @impl true
  defdelegate access(principal, article), to: TestHost

  @impl true
  defdelegate pages(principal), to: TestHost

  @impl true
  defdelegate store_turn(principal, turn), to: TestHost
end

defmodule Ria.TestTokenHost do
  @moduledoc """
  A host whose scope is a signed token's claims (`Ria.Token`), as a service
  running Ria for a system in another language has: the person comes from
  `Ria.Principal.from_claims/1`, and may do what the claims'
  `"permissions"` say.
  """

  @behaviour Ria.Host

  alias Ria.Principal
  alias Ria.TestHost

  @impl true
  defdelegate profile(), to: TestHost

  @impl true
  defdelegate knowledge(), to: TestHost

  @impl true
  def principal(claims), do: Principal.from_claims(claims)

  @impl true
  def access(%Principal{private: claims}, article) do
    permissions = Map.get(claims, "permissions", [])

    if article.requires == [] or Enum.any?(article.requires, &(&1 in permissions)),
      do: :ok,
      else: {:denied, {:missing, article.requires, []}}
  end

  @impl true
  def pages(_principal), do: []

  @impl true
  def store_turn(_principal, _turn), do: :ok
end
