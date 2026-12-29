defmodule Ria.Provider do
  @moduledoc """
  The AI providers the people who look after Ria can pick from in its
  settings (`Ria.Settings`), each with its address, its connector and
  whether it needs a key, so they only choose a provider, paste a key and
  name a model.

  `other/0` is any other address that speaks the chat-completions format,
  such as a self-hosted NVIDIA NIM, vLLM or LM Studio.

  The example model is only a hint for the form: providers rename and
  retire models, so the settings take any name, and "Test connection"
  (`Ria.Model.check/1`) says whether it answers.
  """

  alias Ria.Model.Anthropic
  alias Ria.Model.OpenAICompatible

  @enforce_keys [:id, :name, :connector, :key]
  defstruct [:id, :name, :base_url, :connector, :key, :example, :keys_at, local: false]

  @typedoc """
  * `:id`: kept in the settings, e.g. `"groq"`.
  * `:name`: as the form shows it.
  * `:base_url`: the API root, or `nil` for `other/0` (the form asks).
  * `:connector`: the `Ria.Model` connector that speaks its API.
  * `:key`: `:required` or `:optional`.
  * `:example`: a model name to show as a hint, or `nil`.
  * `:keys_at`: where to get a key, or `nil`.
  * `:local`: `true` when the model runs on the host's own server, so
    questions don't leave it.
  """
  @type t :: %__MODULE__{
          id: String.t(),
          name: String.t(),
          base_url: String.t() | nil,
          connector: module(),
          key: :required | :optional,
          example: String.t() | nil,
          keys_at: String.t() | nil,
          local: boolean()
        }

  @doc """
  The presets, in the order the form lists them.

      iex> Enum.map(Ria.Provider.presets(), & &1.id)
      ["openai", "anthropic", "gemini", "nvidia", "groq", "mistral", "openrouter", "deepseek", "ollama"]
  """
  @spec presets() :: [t()]
  def presets do
    [
      %__MODULE__{
        id: "openai",
        name: "OpenAI",
        base_url: "https://api.openai.com/v1",
        connector: OpenAICompatible,
        key: :required,
        example: "gpt-4.1-mini",
        keys_at: "https://platform.openai.com/api-keys"
      },
      %__MODULE__{
        id: "anthropic",
        name: "Anthropic (Claude)",
        base_url: "https://api.anthropic.com/v1",
        connector: Anthropic,
        key: :required,
        example: "claude-opus-5-6",
        keys_at: "https://platform.claude.com/settings/keys"
      },
      %__MODULE__{
        id: "gemini",
        name: "Google Gemini",
        base_url: "https://generativelanguage.googleapis.com/v1beta/openai",
        connector: OpenAICompatible,
        key: :required,
        example: "gemini-2.5-flash",
        keys_at: "https://aistudio.google.com/apikey"
      },
      %__MODULE__{
        id: "nvidia",
        name: "NVIDIA",
        base_url: "https://integrate.api.nvidia.com/v1",
        connector: OpenAICompatible,
        key: :required,
        example: "meta/llama-3.3-70b-instruct",
        keys_at: "https://build.nvidia.com/settings/api-keys"
      },
      %__MODULE__{
        id: "groq",
        name: "Groq",
        base_url: "https://api.groq.com/openai/v1",
        connector: OpenAICompatible,
        key: :required,
        example: "llama-3.3-70b-versatile",
        keys_at: "https://console.groq.com/keys"
      },
      %__MODULE__{
        id: "mistral",
        name: "Mistral",
        base_url: "https://api.mistral.ai/v1",
        connector: OpenAICompatible,
        key: :required,
        example: "mistral-small-latest",
        keys_at: "https://console.mistral.ai/api-keys"
      },
      %__MODULE__{
        id: "openrouter",
        name: "OpenRouter",
        base_url: "https://openrouter.ai/api/v1",
        connector: OpenAICompatible,
        key: :required,
        example: "openai/gpt-4.1-mini",
        keys_at: "https://openrouter.ai/keys"
      },
      %__MODULE__{
        id: "deepseek",
        name: "DeepSeek",
        base_url: "https://api.deepseek.com/v1",
        connector: OpenAICompatible,
        key: :required,
        example: "deepseek-chat",
        keys_at: "https://platform.deepseek.com/api_keys"
      },
      %__MODULE__{
        id: "ollama",
        name: "Ollama on this server",
        base_url: "http://localhost:11434/v1",
        connector: OpenAICompatible,
        key: :optional,
        example: "ria-dev",
        local: true
      }
    ]
  end

  @doc "Any other address that speaks the chat-completions format."
  @spec other() :: t()
  def other do
    %__MODULE__{
      id: "other",
      name: "Another address (chat-completions format)",
      base_url: nil,
      connector: OpenAICompatible,
      key: :optional
    }
  end

  @doc "The presets, then `other/0`: every choice the form offers."
  @spec all() :: [t()]
  def all, do: presets() ++ [other()]

  @doc """
  The provider with `id`, or `nil`.

      iex> Ria.Provider.get("nvidia").base_url
      "https://integrate.api.nvidia.com/v1"
      iex> Ria.Provider.get("nope")
      nil
  """
  @spec get(String.t() | nil) :: t() | nil
  def get(id), do: Enum.find(all(), &(&1.id == id))
end
