defmodule Combo.Routing.Pipeline do
  @moduledoc false

  alias Combo.Routing.NestingStack
  alias Combo.Routing.Utils
  alias Combo.Utils.ModuleAttribute

  @pipelines :combo_routing_pipelines
  @pipeline_plugs :combo_routing_pipeline_plugs

  @doc false
  def setup(module) do
    ModuleAttribute.put(module, @pipelines, MapSet.new())
    ModuleAttribute.put(module, @pipeline_plugs, nil)
  end

  @doc false
  def add_pipeline(env, name, block) do
    __validate_pipeline__!(env, name, :macro_expansion)

    quote do
      name = unquote(name)

      unquote(__MODULE__).__validate_pipeline__!(
        unquote(Macro.escape(env)),
        name,
        :module_body_evaluation
      )

      NestingStack.push(__MODULE__, :pipeline)

      try do
        ModuleAttribute.update(__MODULE__, unquote(@pipelines), &MapSet.put(&1, name))
        ModuleAttribute.put(__MODULE__, unquote(@pipeline_plugs), [])

        unquote(block)
        unquote(build_pipeline_def())
      after
        ModuleAttribute.put(__MODULE__, unquote(@pipeline_plugs), nil)
        NestingStack.pop(__MODULE__)
      end
    end
  end

  defp build_pipeline_def do
    quote bind_quoted: [plugs_attr: @pipeline_plugs] do
      {conn, body} =
        with plugs = ModuleAttribute.get(__MODULE__, plugs_attr) do
          Plug.Builder.compile(__ENV__, plugs, init_mode: Combo.plug_init_mode())
        end

      def unquote(name)(unquote(conn), _opts) do
        try do
          unquote(body)
        rescue
          e in Plug.Conn.WrapperError ->
            Plug.Conn.WrapperError.reraise(e)
        catch
          :error, reason ->
            Plug.Conn.WrapperError.reraise(unquote(conn), :error, reason, __STACKTRACE__)
        end
      end
    end
  end

  @doc false
  def __validate_pipeline__!(env, name, :macro_expansion) do
    assert_pipeline_valid_expansion_context!(env, name)
  end

  def __validate_pipeline__!(env, name, :module_body_evaluation) do
    assert_pipeline_valid_evaluation_context!(env, name)
    assert_pipeline_valid_name!(env, name)
    assert_pipeline_not_declared!(env, name)
    assert_pipeline_no_local_conflict!(env, name)
    assert_pipeline_no_import_conflict!(env, name)
  end

  defp assert_pipeline_valid_expansion_context!(env, name) do
    # Pipelines must be declared in a module, outside functions and macros.
    if not is_nil(env.module) and is_nil(env.function),
      do: :ok,
      else:
        pipeline_error!(env, name, "it must be declared at the module root", &Macro.to_string/1)
  end

  defp assert_pipeline_valid_evaluation_context!(env, name) do
    # Pipelines must be declared at the module root.
    if NestingStack.current(env.module) == :root,
      do: :ok,
      else: pipeline_error!(env, name, "it must be declared at the module root")
  end

  defp assert_pipeline_valid_name!(env, name) do
    cond do
      not is_atom(name) ->
        pipeline_error!(env, name, "its name is not an atom")

      Macro.classify_atom(name) != :identifier ->
        pipeline_error!(env, name, "its name is not a valid identifier")

      true ->
        :ok
    end
  end

  defp assert_pipeline_not_declared!(env, name) do
    pipelines = ModuleAttribute.get(env.module, @pipelines)

    if not MapSet.member?(pipelines, name),
      do: :ok,
      else: pipeline_error!(env, name, "it is already declared")
  end

  defp assert_pipeline_no_local_conflict!(env, name) do
    if not Module.defines?(env.module, {name, 2}),
      do: :ok,
      else: pipeline_error!(env, name, "#{name}/2 is already defined in #{inspect(env.module)}")
  end

  defp assert_pipeline_no_import_conflict!(env, name) do
    with imports = env.macros ++ env.functions,
         {module, _} <- Enum.find(imports, fn {_, imports} -> {name, 2} in imports end) do
      pipeline_error!(env, name, "#{name}/2 is already imported from #{inspect(module)}")
    else
      _ -> :ok
    end
  end

  defp pipeline_error!(caller, name, reason, formatter \\ &inspect/1) do
    raise CompileError,
      file: caller.file,
      line: caller.line,
      description: "cannot declare pipeline #{formatter.(name)} because #{reason}"
  end

  @doc false
  def add_plug(env, plug, opts) do
    __validate_plug__!(env, plug, :macro_expansion)
    {expanded_plug, opts} = Utils.expand_plug_and_opts(plug, opts, env)

    quote do
      plug = unquote(expanded_plug)

      unquote(__MODULE__).__validate_plug__!(
        unquote(Macro.escape(env)),
        plug,
        :module_body_evaluation
      )

      # Evaluate options only after validation to avoid side effects from invalid declarations.
      opts = unquote(opts)

      plugs = ModuleAttribute.get(__MODULE__, unquote(@pipeline_plugs))

      ModuleAttribute.put(__MODULE__, unquote(@pipeline_plugs), [
        {plug, opts, true} | plugs
      ])
    end
  end

  @doc false
  def __validate_plug__!(env, plug, :macro_expansion) do
    assert_plug_valid_expansion_context!(env, plug)
  end

  def __validate_plug__!(env, plug, :module_body_evaluation) do
    assert_plug_valid_evaluation_context!(env, plug)
    assert_plug_valid_name!(env, plug)
  end

  defp assert_plug_valid_expansion_context!(env, plug) do
    # Plugs must be declared in a module, outside functions and macros.
    if not is_nil(env.module) and is_nil(env.function),
      do: :ok,
      else: plug_error!(env, plug, "it must be declared inside a pipeline", &Macro.to_string/1)
  end

  defp assert_plug_valid_evaluation_context!(env, plug) do
    # Plugs must be declared inside a pipeline.
    if NestingStack.current(env.module) == :pipeline,
      do: :ok,
      else: plug_error!(env, plug, "it must be declared inside a pipeline")
  end

  defp assert_plug_valid_name!(env, plug) do
    if is_atom(plug),
      do: :ok,
      else: plug_error!(env, plug, "it is not an atom")
  end

  defp plug_error!(caller, plug, reason, formatter \\ &inspect/1) do
    raise CompileError,
      file: caller.file,
      line: caller.line,
      description: "cannot declare plug #{formatter.(plug)} because #{reason}"
  end
end
