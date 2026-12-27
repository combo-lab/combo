defmodule Combo.Routing.Utils do
  @moduledoc false

  def expand_plug_and_opts(plug, opts, caller) do
    {expand_plug(plug, caller), expand_plug_opts(opts, caller)}
  end

  def expand_plug(plug, caller) do
    if Combo.plug_init_mode() == :runtime do
      expand_alias(plug, caller)
    else
      plug
    end
  end

  def expand_plug_opts(opts, caller) do
    if Combo.plug_init_mode() == :runtime and Macro.quoted_literal?(opts) do
      Macro.prewalk(opts, &expand_alias(&1, caller))
    else
      opts
    end
  end

  def expand_alias({:__aliases__, _, _} = alias, env),
    do: Macro.expand(alias, %{env | function: {:init, 1}})

  def expand_alias(other, _env), do: other

  # Path

  def validate_path!("/" <> _ = path), do: path

  def validate_path!(path) when is_binary(path) do
    raise ArgumentError, "route path must begin with a slash, got: #{inspect(path)}"
  end

  def validate_path!(path) do
    raise ArgumentError, "route path must be a string, got: #{inspect(path)}"
  end

  # from https://github.com/elixir-plug/plug/blob/59cf2b552d2130398e27cd192157faf12d1356f5/lib/plug/conn/adapter.ex#L54
  def split_path(path) when is_binary(path) do
    segments = :binary.split(path, "/", [:global])
    for segment <- segments, segment != "", do: segment
  end

  def build_path(path_info) when is_list(path_info) do
    "/" <> Enum.join(path_info, "/")
  end

  def build_path_info_match(path_info) when is_list(path_info) do
    path_info
    |> build_path()
    |> Plug.Router.Utils.build_path_match()
  end

  def static_path?(path) when is_binary(path) do
    case Plug.Router.Utils.build_path_match(path) do
      {[], _} -> true
      _ -> false
    end
  end
end
