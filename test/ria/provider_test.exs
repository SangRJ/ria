defmodule Ria.ProviderTest do
  use ExUnit.Case, async: true
  doctest Ria.Provider

  alias Ria.Model.Anthropic
  alias Ria.Model.OpenAICompatible
  alias Ria.Provider

  test "every preset is complete, with a unique id" do
    presets = Provider.presets()

    assert presets |> Enum.map(& &1.id) |> Enum.uniq() |> length() == length(presets)

    for provider <- presets do
      assert provider.name != ""
      assert provider.connector in [OpenAICompatible, Anthropic]
      assert provider.key in [:required, :optional]
      assert is_binary(provider.example)

      uri = URI.parse(provider.base_url)

      if provider.local do
        assert uri.scheme == "http" and uri.host == "localhost"
      else
        assert uri.scheme == "https", "#{provider.id} must use https"
        assert provider.key == :required
        assert String.starts_with?(provider.keys_at, "https://")
      end
    end
  end

  test "Claude goes through Anthropic's own API, the rest through chat completions" do
    assert %Provider{connector: Anthropic, base_url: "https://api.anthropic.com/v1"} =
             Provider.get("anthropic")

    assert %Provider{connector: OpenAICompatible, key: :required, example: example} =
             Provider.get("nvidia")

    assert example =~ "/"
  end

  test "another address asks for its URL and needs no key" do
    assert %Provider{id: "other", base_url: nil, key: :optional, connector: OpenAICompatible} =
             Provider.other()

    assert List.last(Provider.all()) == Provider.other()
    assert Provider.get("other") == Provider.other()
    assert Provider.get(nil) == nil
  end
end
