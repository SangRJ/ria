defmodule Ria.Profile do
  @moduledoc """
  How a host system describes itself to Ria.

  The profile sets the assistant's boundaries: the system it helps with, what
  is in scope, what it must decline, and where users get further help. Hosts
  build one with `new/1`, which rejects missing, blank, mistyped or unknown
  fields so a typo can't quietly widen or blank out the assistant's scope.

  Fields:

    * `:system_name` (required): the system's name, e.g. `"Acme ERP"`.
    * `:description` (required): one paragraph on what the system is for.
    * `:name`: the assistant's name as users see it. Defaults to
      `Ria.default_name/0`.
    * `:in_scope`: topics the assistant helps with, as short phrases.
    * `:out_of_scope`: topics it always declines, as short phrases.
    * `:support`: how users reach a person for more help, or `nil`.
    * `:decline`: the sentence the assistant answers an off-topic question
      with. Defaults to "I can only help with questions about <system>."
    * `:blocked`: what it answers a question `Ria.Guard` blocked. Defaults
      to "I can't help with that. Ask me how to do something in <system>."
    * `:paused`: what it answers someone past the settings' lockout
      (`Ria.Settings`'s `:lockout_after`). Defaults to "I can't take more
      questions from you today.", then `:support`.
    * `:locale`: the default answer language. Defaults to `"en"`.
    * `:example`: a question to show as an example in the question box,
      e.g. `"How do I write off damaged stock?"`, or `nil`.
  """

  @enforce_keys [:system_name, :description]
  defstruct name: nil,
            system_name: nil,
            description: nil,
            in_scope: [],
            out_of_scope: [],
            support: nil,
            decline: nil,
            blocked: nil,
            paused: nil,
            locale: "en",
            example: nil

  @type t :: %__MODULE__{
          name: String.t(),
          system_name: String.t(),
          description: String.t(),
          in_scope: [String.t()],
          out_of_scope: [String.t()],
          support: String.t() | nil,
          decline: String.t(),
          blocked: String.t(),
          paused: String.t(),
          locale: String.t(),
          example: String.t() | nil
        }

  @type error ::
          {:missing, [atom()]}
          | {:unknown, [atom()]}
          | {:invalid, atom()}

  @required [:system_name, :description]
  @text_fields [:name, :system_name, :description, :decline, :blocked, :paused, :locale]
  @list_fields [:in_scope, :out_of_scope]
  @optional_text [:support, :example]
  @known @optional_text ++ @text_fields ++ @list_fields

  @doc """
  Builds a profile from a keyword list or a map with atom keys.

      iex> {:ok, profile} = Ria.Profile.new(system_name: "Acme ERP", description: "An ERP.")
      iex> profile.name
      "R.I.A"
  """
  @spec new(keyword() | map()) :: {:ok, t()} | {:error, error()}
  def new(attrs) when is_list(attrs) or is_map(attrs) do
    attrs = Map.new(attrs)

    with :ok <- check_unknown(attrs),
         :ok <- check_missing(attrs),
         :ok <- check_fields(attrs) do
      attrs =
        attrs
        |> Map.put_new(:name, Ria.default_name())
        |> Map.put_new(:decline, "I can only help with questions about #{attrs.system_name}.")
        |> Map.put_new(
          :blocked,
          "I can't help with that. Ask me how to do something in #{attrs.system_name}."
        )
        |> Map.put_new(
          :paused,
          Enum.join(
            Enum.reject(
              ["I can't take more questions from you today.", attrs[:support]],
              &is_nil/1
            ),
            " "
          )
        )

      {:ok, struct!(__MODULE__, attrs)}
    end
  end

  defp check_unknown(attrs) do
    case attrs |> Map.keys() |> Enum.reject(&(&1 in @known)) do
      [] -> :ok
      unknown -> {:error, {:unknown, Enum.sort(unknown)}}
    end
  end

  defp check_missing(attrs) do
    case Enum.reject(@required, &Map.has_key?(attrs, &1)) do
      [] -> :ok
      missing -> {:error, {:missing, missing}}
    end
  end

  defp check_fields(attrs) do
    Enum.find_value(attrs, :ok, fn {field, value} ->
      if valid?(field, value), do: nil, else: {:error, {:invalid, field}}
    end)
  end

  defp valid?(field, value) when field in @text_fields, do: text?(value)
  defp valid?(field, value) when field in @list_fields, do: text_list?(value)
  defp valid?(field, value) when field in @optional_text, do: is_nil(value) or text?(value)

  defp text?(value), do: is_binary(value) and String.trim(value) != ""

  defp text_list?(value), do: is_list(value) and Enum.all?(value, &text?/1)
end
