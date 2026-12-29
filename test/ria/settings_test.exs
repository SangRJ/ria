defmodule Ria.SettingsTest do
  use ExUnit.Case, async: true
  doctest Ria.Settings

  alias Ria.Model.Anthropic
  alias Ria.Model.OpenAICompatible
  alias Ria.Settings
  alias Ria.TestBareHost
  alias Ria.TestHost

  @groq %{
    "mode" => "both",
    "provider" => "groq",
    "model" => "llama-3.3-70b-versatile",
    "api_key" => "gsk_0123456789abcdef"
  }

  defp groq do
    {:ok, settings} = Settings.change(%Settings{}, @groq)
    settings
  end

  describe "for/2" do
    test "the host's saved settings, or the defaults" do
      principal = TestHost.principal(%{test: self(), settings: groq()})
      assert Settings.for(TestHost, principal) == groq()

      assert Settings.for(TestHost, TestHost.principal(%{test: self()})) == %Settings{}
      assert Settings.for(TestBareHost, TestHost.principal(%{test: self()})) == %Settings{}
    end

    test "the defaults let the host's own model answer, with the articles under it" do
      assert %Settings{mode: :both, provider: nil, timeout: 60} = %Settings{}
      assert Settings.ai?(%Settings{})
      assert Settings.model_spec(%Settings{}) == nil
    end
  end

  describe "change/2" do
    test "a preset's address is its own, whatever was sent" do
      assert {:ok, settings} =
               Settings.change(%Settings{}, Map.put(@groq, "base_url", "https://evil.test/v1"))

      assert settings.base_url == "https://api.groq.com/openai/v1"
    end

    test "another address must be a web address" do
      params = %{"provider" => "other", "model" => "m", "base_url" => "ftp://nim.local"}

      assert Settings.change(%Settings{}, params) ==
               {:error, [base_url: "must start with http:// or https://"]}

      assert {:ok, %Settings{base_url: "http://nim.local:8000/v1", api_key: nil}} =
               Settings.change(%Settings{}, %{params | "base_url" => " http://nim.local:8000/v1 "})
    end

    test "a field left out stays; one sent blank is cleared" do
      settings = groq()

      assert {:ok, %Settings{model: "llama-3.3-70b-versatile", timeout: 90}} =
               Settings.change(settings, %{"timeout" => "90"})

      assert {:ok, %Settings{reasoning_effort: nil, daily_limit: nil}} =
               Settings.change(%{settings | reasoning_effort: "low", daily_limit: 5}, %{
                 "reasoning_effort" => "",
                 "daily_limit" => ""
               })
    end

    test "a blank key keeps the saved one; a new one replaces it" do
      settings = groq()

      assert {:ok, %Settings{api_key: "gsk_0123456789abcdef"}} =
               Settings.change(settings, %{"api_key" => " ", "model" => "other-model"})

      assert {:ok, %Settings{api_key: "gsk_new_key_000000"}} =
               Settings.change(settings, %{"api_key" => "gsk_new_key_000000"})
    end

    test "a saved key never follows the settings to another address" do
      assert {:ok, %Settings{provider: "mistral", api_key: nil}} =
               Settings.change(groq(), %{"mode" => "articles", "provider" => "mistral"})

      assert {:ok, %Settings{provider: nil, base_url: nil, api_key: nil}} =
               Settings.change(groq(), %{"provider" => ""})

      # With the AI on, another provider needs its own key typed.
      assert Settings.change(groq(), %{"provider" => "openai", "model" => "gpt-4.1-mini"}) ==
               {:error, [api_key: "is needed for OpenAI"]}
    end

    test "an AI answer needs the whole connection; help articles need none" do
      assert {:error, errors} =
               Settings.change(%Settings{}, %{"mode" => "ai", "provider" => "other"})

      assert errors == [base_url: "is needed for AI answers", model: "is needed for AI answers"]

      assert {:ok, %Settings{mode: :articles}} =
               Settings.change(%Settings{}, %{"mode" => "articles", "provider" => "anthropic"})

      # No provider: the host's own model answers, so nothing more is needed.
      assert {:ok, %Settings{mode: :ai, provider: nil}} =
               Settings.change(%Settings{}, %{"mode" => "ai"})

      # A local model needs no key.
      assert {:ok, %Settings{provider: "ollama", api_key: nil}} =
               Settings.change(%Settings{}, %{"provider" => "ollama", "model" => "ria-dev"})
    end

    test "rejects values a form can't offer" do
      assert Settings.change(%Settings{}, %{
               "mode" => "magic",
               "provider" => "skynet",
               "timeout" => "soon",
               "reasoning_effort" => "max",
               "daily_limit" => "-1",
               "model" => String.duplicate("m", 201),
               "api_key" => String.duplicate("k", 501)
             }) ==
               {:error,
                [
                  mode: "must be articles, ai or both",
                  provider: "isn't one Ria knows",
                  model: "must be at most 200 characters",
                  timeout: "must be between 5 and 600 seconds",
                  reasoning_effort: "must be none, low, medium or high",
                  daily_limit: "must be a number from 0 to 100000, or empty",
                  api_key: "must be at most 500 characters"
                ]}
    end

    test "takes atom keys and values, and integers" do
      assert {:ok, %Settings{mode: :articles, timeout: 30, daily_limit: 0}} =
               Settings.change(%Settings{}, %{mode: :articles, timeout: 30, daily_limit: 0})
    end
  end

  describe "model_spec/1" do
    test "a chat-completions provider, with the effort and the time to wait" do
      {:ok, settings} =
        Settings.change(groq(), %{"reasoning_effort" => "none", "timeout" => "120"})

      assert Settings.model_spec(settings) ==
               {OpenAICompatible,
                [
                  base_url: "https://api.groq.com/openai/v1",
                  model: "llama-3.3-70b-versatile",
                  api_key: "gsk_0123456789abcdef",
                  receive_timeout: 120_000,
                  extra: %{"reasoning_effort" => "none"}
                ]}
    end

    test "Claude, through Anthropic's own API; it can't stop thinking, so none is low" do
      {:ok, settings} =
        Settings.change(%Settings{}, %{
          "provider" => "anthropic",
          "model" => "claude-opus-5-6",
          "api_key" => "sk-ant-0123456789",
          "reasoning_effort" => "none"
        })

      assert {Anthropic, opts} = Settings.model_spec(settings)
      assert opts[:effort] == "low"
      assert opts[:base_url] == "https://api.anthropic.com/v1"
      assert opts[:api_key] == "sk-ant-0123456789"

      assert {Anthropic, opts} =
               Settings.model_spec(%{settings | reasoning_effort: nil, req_options: [plug: :x]})

      assert opts[:effort] == nil
      assert opts[:req_options] == [plug: :x]
    end

    test "nothing while the connection is incomplete" do
      assert Settings.model_spec(%{groq() | api_key: nil}) == nil
      assert Settings.model_spec(%{groq() | model: " "}) == nil
      assert Settings.model_spec(%Settings{provider: "other", model: "m"}) == nil
    end
  end

  describe "the key" do
    test "is never shown: a hint, a flag, and nothing in params or inspect" do
      settings = groq()

      assert Settings.key_hint(settings) == "cdef"
      assert Settings.key?(settings)
      refute Settings.key?(Settings.remove_key(settings))
      assert Settings.key_hint(%Settings{}) == nil

      assert Settings.to_params(settings)["api_key"] == ""
      refute inspect(settings) =~ "gsk_"
      refute inspect(Settings.to_params(settings)) =~ "gsk_"
    end
  end

  test "to_params/1 gives a form what change/2 takes back" do
    settings = %{groq() | reasoning_effort: "low", daily_limit: 20, timeout: 45}
    assert {:ok, ^settings} = Settings.change(settings, Settings.to_params(settings))
    assert Settings.to_params(%Settings{})["provider"] == ""
  end

  describe "security and chat fields" do
    test "have safe defaults" do
      assert %Settings{
               guard_injection: :block,
               guard_bypass: :flag,
               guard_code: :block,
               lockout_after: nil,
               max_question: 2_000,
               redact: true,
               human_chat: true,
               chat_note: nil
             } = %Settings{}
    end

    test "take a form's values; a blank number is none or the default" do
      assert {:ok, settings} =
               Settings.change(%Settings{lockout_after: 4, max_question: 500}, %{
                 "guard_injection" => "flag",
                 "guard_bypass" => "off",
                 "guard_code" => :block,
                 "lockout_after" => "",
                 "max_question" => " ",
                 "redact" => "false",
                 "human_chat" => "false",
                 "chat_note" => " We reply within an hour. "
               })

      assert %Settings{
               guard_injection: :flag,
               guard_bypass: :off,
               guard_code: :block,
               lockout_after: nil,
               max_question: 2_000,
               redact: false,
               human_chat: false,
               chat_note: "We reply within an hour."
             } = settings
    end

    test "a security change doesn't trip over an unfinished connection" do
      unfinished = %Settings{
        mode: :ai,
        provider: "groq",
        base_url: "https://api.groq.com/openai/v1"
      }

      assert {:ok, %Settings{redact: false}} = Settings.change(unfinished, %{"redact" => false})
    end

    test "every field belongs to one group, and to_params/1 has them all" do
      fields =
        Settings.fields(:answers) ++ Settings.fields(:appearance) ++ Settings.fields(:security)

      assert fields == Enum.uniq(fields)
      assert Enum.sort(fields) == Enum.sort(Map.keys(Settings.to_params(%Settings{})))
    end
  end

  describe "where the drawer's button floats" do
    test "bottom right and always shown, until changed" do
      assert %Settings{position: :bottom_right, launcher: :always} = %Settings{}

      assert %{"position" => "bottom_right", "launcher" => "always"} =
               Settings.to_params(%Settings{})
    end

    test "takes any position and launcher the form offers" do
      for position <- Settings.positions(), launcher <- Settings.launchers() do
        params = %{"position" => to_string(position), "launcher" => to_string(launcher)}

        assert {:ok, %Settings{position: ^position, launcher: ^launcher}} =
                 Settings.change(%Settings{}, params)
      end
    end

    test "refuses anything else, and keeps what was saved" do
      assert Settings.change(%Settings{}, %{"position" => "middle", "launcher" => "sometimes"}) ==
               {:error,
                [
                  position: "must be bottom_right, bottom_left, top_right or top_left",
                  launcher: "must be always, wide or never"
                ]}

      assert {:ok, %Settings{position: :top_left, launcher: :never}} =
               Settings.change(%Settings{position: :top_left, launcher: :never}, %{
                 "mode" => "both"
               })
    end
  end

  describe "to_stored/1 and from_stored/2" do
    @kept %Settings{
      mode: :ai,
      provider: "groq",
      base_url: "https://api.groq.com/openai/v1",
      model: "llama-3.3-70b-versatile",
      api_key: "gsk_0123456789abcdef",
      reasoning_effort: "low",
      chat_note: "We reply within the hour.",
      launcher: :never,
      lockout_after: 3
    }

    test "keep everything but the key, and read it back with it" do
      stored = Settings.to_stored(@kept)

      refute Map.has_key?(stored, "api_key")
      refute inspect(stored) =~ "gsk_"
      assert Settings.from_stored(stored, @kept.api_key) == @kept
    end

    test "read what an older Ria kept, with today's defaults for the rest" do
      settings = Settings.from_stored(%{"mode" => "articles", "timeout" => 30})

      assert %Settings{mode: :articles, timeout: 30, position: :bottom_right, redact: true} =
               settings
    end

    test "leave a kept value Ria no longer takes at its default, and keep the rest" do
      stored = %{Settings.to_stored(@kept) | "timeout" => 9_000, "position" => "middle"}
      settings = Settings.from_stored(stored, @kept.api_key)

      assert settings.timeout == 60
      assert settings.position == :bottom_right
      assert %Settings{model: "llama-3.3-70b-versatile", launcher: :never} = settings
    end

    test "keep the rest when the key is lost" do
      settings = Settings.from_stored(Settings.to_stored(@kept), nil)

      assert %Settings{mode: :ai, provider: "groq", api_key: nil, lockout_after: 3} = settings
    end

    test "take atom keys too" do
      assert Settings.from_stored(%{mode: :articles}).mode == :articles
    end
  end

  describe "model/3" do
    test "the settings' provider, else the host's own model; none for articles only" do
      principal = TestHost.principal(%{test: self(), model: {Ria.Model.Fake, []}})

      assert Settings.model(%Settings{}, TestHost, principal) == {Ria.Model.Fake, []}
      assert {OpenAICompatible, _opts} = Settings.model(groq(), TestHost, principal)
      assert Settings.model(%Settings{mode: :articles}, TestHost, principal) == nil
      assert Settings.model(%Settings{}, TestBareHost, principal) == nil
    end

    test "an address typed for another provider stays off private networks" do
      other = %Settings{provider: "other", base_url: "http://10.0.0.5/v1", model: "m"}
      public = %{other | base_url: "https://nim.example.com/v1"}

      refused = TestHost.principal(%{test: self(), allow_private: false})
      allowed = TestHost.principal(%{test: self(), allow_private: true})

      assert Settings.model(other, TestHost, refused) == nil
      assert {OpenAICompatible, opts} = Settings.model(other, TestHost, allowed)
      refute opts[:public_only]

      assert {OpenAICompatible, opts} = Settings.model(public, TestHost, refused)
      assert opts[:public_only]

      assert Settings.private_address?(other)
      refute Settings.private_address?(public)

      refute Settings.private_address?(%Settings{
               provider: "ollama",
               base_url: "http://localhost:11434/v1"
             })
    end

    test "outside?/3 tells whether questions leave the host's servers" do
      principal = TestHost.principal(%{test: self(), model: {Ria.Model.Fake, []}})

      assert Settings.outside?(groq(), TestHost, principal)
      assert Settings.outside?(%Settings{}, TestHost, principal)
      refute Settings.outside?(%Settings{mode: :articles}, TestHost, principal)

      ollama = %Settings{provider: "ollama", base_url: "http://localhost:11434/v1", model: "m"}
      refute Settings.outside?(ollama, TestHost, principal)
    end

    test "outside?/3 believes a host whose own model runs on its own servers" do
      local = TestHost.principal(%{test: self(), model: {Ria.Model.Fake, local: true}})
      remote = TestHost.principal(%{test: self(), model: {Ria.Model.Fake, local: false}})
      none = TestHost.principal(%{test: self(), model: nil})

      refute Settings.outside?(%Settings{}, TestHost, local)
      assert Settings.outside?(%Settings{}, TestHost, remote)
      refute Settings.outside?(%Settings{}, TestHost, none)

      # A provider chosen in the settings answers instead of the host's model.
      assert Settings.outside?(groq(), TestHost, local)
    end
  end
end
