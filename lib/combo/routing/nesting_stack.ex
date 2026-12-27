defmodule Combo.Routing.NestingStack do
  @moduledoc false

  @frame_attr :combo_routing_nesting_stack_frames
  @valid_frames [:scope, :pipeline]

  def setup(module) do
    Module.put_attribute(module, @frame_attr, [:root])
  end

  def current(module) do
    module
    |> Module.get_attribute(@frame_attr)
    |> hd()
  end

  def push(module, frame) when frame in @valid_frames do
    frames = Module.get_attribute(module, @frame_attr)
    Module.put_attribute(module, @frame_attr, [frame | frames])
  end

  def pop(module) do
    case Module.get_attribute(module, @frame_attr) do
      [_ | [_ | _] = rest] ->
        Module.put_attribute(module, @frame_attr, rest)

      [:root] ->
        raise "cannot pop the :root frame"
    end
  end
end
