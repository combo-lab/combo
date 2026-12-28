defmodule Combo.RoutingTest.SampleController do
  use Support.Controller
  def index(conn, _params), do: text(conn, "index")
  def crash(_conn, _params), do: raise("crash!")
  def noop_plug(conn, _opts), do: conn
end

alias Combo.RoutingTest.SampleController

defmodule Combo.RoutingTest.Router do
  use Support.Router

  # This should work even if the import comes
  # after the Combo.Router definition
  import SampleController, only: [noop_plug: 2]

  pipeline :browser do
    plug :push_stack, "browser"
  end

  pipeline :api do
    plug :push_stack, "api"
  end

  pipeline :params do
    plug :put_params
  end

  pipeline :halt do
    plug :stop
  end

  pipeline :halt_again do
    plug :stop
  end

  get "/root", SampleController, :index
  put "/root/:id", SampleController, :index
  get "/route_that_crashes", SampleController, :crash

  scope "/browser" do
    pipe_through :browser
    get "/root", SampleController, :index

    scope "/api" do
      pipe_through :api
      get "/root", SampleController, :index
    end

    scope "/:id" do
      pipe_through :params
      get "/", SampleController, :index
    end
  end

  scope "/browser-api" do
    pipe_through [:browser, :api]
    get "/root", SampleController, :index
  end

  scope "/stop" do
    pipe_through [:noop_plug, :halt, :halt_again]
    get "/", SampleController, :index
  end

  defp stop(conn, _) do
    conn |> send_resp(200, "stop") |> halt
  end

  defp push_stack(conn, value) do
    assign(conn, :stack, [value | conn.assigns[:stack] || []])
  end

  defp put_params(conn, _) do
    assign(conn, :params, conn.params)
  end
end

alias Combo.RoutingTest.Router

defmodule PipelineMacros do
  defmacro build_pipeline do
    quote do
      pipeline :browser do
        plug Plug.Head
      end
    end
  end
end

defmodule Combo.RoutingTest do
  use ExUnit.Case, async: true
  use Support.RouterHelper

  setup do
    Logger.put_process_level(self(), :none)
    %{module: &build_module/0}
  end

  defp build_module do
    Module.concat(__MODULE__, "RoutingModule#{System.unique_integer([:positive])}")
  end

  describe "pipeline/2 validation" do
    test "rejects declarations outside a module" do
      source = """
      import Combo.Router, only: [pipeline: 2]

      pipeline :browser do
      end
      """

      error = assert_raise CompileError, fn -> Code.compile_string(source, "routing.ex") end

      assert error.file == "routing.ex"
      assert error.line == 3

      assert error.description ==
               "cannot declare pipeline :browser because it must be declared at the module root"
    end

    test "rejects declarations inside a function", %{module: module} do
      error =
        assert_raise CompileError, fn ->
          defmodule module.() do
            use Combo.Router

            def foo do
              pipeline :browser do
              end
            end
          end
        end

      assert error.description ==
               "cannot declare pipeline :browser because it must be declared at the module root"

      error =
        assert_raise CompileError, fn ->
          defmodule module.() do
            use Combo.Router

            defp foo do
              pipeline :browser do
              end
            end
          end
        end

      assert error.description ==
               "cannot declare pipeline :browser because it must be declared at the module root"
    end

    test "rejects declarations inside a macro", %{module: module} do
      error =
        assert_raise CompileError, fn ->
          defmodule module.() do
            use Combo.Router

            defmacro foo do
              pipeline :browser do
              end
            end
          end
        end

      assert error.description ==
               "cannot declare pipeline :browser because it must be declared at the module root"

      error =
        assert_raise CompileError, fn ->
          defmodule module.() do
            use Combo.Router

            defmacrop foo do
              pipeline :browser do
              end
            end
          end
        end

      assert error.description ==
               "cannot declare pipeline :browser because it must be declared at the module root"
    end

    test "rejects declarations inside a pipeline", %{module: module} do
      error =
        assert_raise CompileError, fn ->
          defmodule module.() do
            use Combo.Router

            pipeline :browser do
              pipeline :api do
              end
            end
          end
        end

      assert error.description ==
               "cannot declare pipeline :api because it must be declared at the module root"
    end

    test "rejects declarations inside a scope", %{module: module} do
      error =
        assert_raise CompileError, fn ->
          defmodule module.() do
            use Combo.Router

            scope "/admin" do
              pipeline :browser do
              end
            end
          end
        end

      assert error.description ==
               "cannot declare pipeline :browser because it must be declared at the module root"
    end

    test "rejects nested declarations generated by macros", %{module: module} do
      error =
        assert_raise CompileError, fn ->
          defmodule module.() do
            use Combo.Router
            import PipelineMacros, only: [build_pipeline: 0]

            scope "/admin" do
              build_pipeline()
            end
          end
        end

      assert error.description ==
               "cannot declare pipeline :browser because it must be declared at the module root"
    end

    test "rejects names that are not atoms", %{module: module} do
      error =
        assert_raise CompileError, fn ->
          defmodule module.() do
            use Combo.Router

            pipeline "browser" do
            end
          end
        end

      assert error.description ==
               ~s(cannot declare pipeline "browser" because its name is not an atom)
    end

    test "rejects names that are not identifiers", %{module: module} do
      for name <- [:Browser, :"some-name", :+, MyModule] do
        error =
          assert_raise CompileError, fn ->
            defmodule module.() do
              use Combo.Router

              pipeline name do
              end
            end
          end

        assert error.description ==
                 "cannot declare pipeline #{inspect(name)} because its name is not a valid identifier"
      end
    end

    test "allows names classified as identifiers", %{module: module} do
      router = module.()
      names = [:_browser, :browser?, :browser!, nil, true, false]

      defmodule router do
        use Combo.Router

        for name <- names do
          pipeline name do
          end
        end
      end

      for name <- names do
        assert function_exported?(router, name, 2)
      end
    end

    test "rejects duplicate declarations", %{module: module} do
      source = """
      defmodule #{inspect(module.())} do
        use Combo.Router

        pipeline :browser do
        end

        pipeline :browser do
        end
      end
      """

      error = assert_raise CompileError, fn -> Code.compile_string(source) end

      assert error.line == 7

      assert error.description ==
               "cannot declare pipeline :browser because it is already declared"
    end

    test "rejects names that conflict with local functions or macros", %{module: module} do
      for kind <- [:def, :defp, :defmacro, :defmacrop] do
        router = module.()

        source = """
        defmodule #{inspect(router)} do
          use Combo.Router

          #{kind} browser(conn, _opts), do: conn

          pipeline :browser do
          end
        end
        """

        error = assert_raise CompileError, fn -> Code.compile_string(source) end

        assert error.description ==
                 "cannot declare pipeline :browser " <>
                   "because browser/2 is already defined in #{inspect(router)}"
      end
    end

    test "allows local functions and macros with the same name but different arities", %{
      module: module
    } do
      for kind <- [:def, :defp, :defmacro, :defmacrop] do
        router = module.()

        source = """
        defmodule #{inspect(router)} do
          use Combo.Router

          #{kind} browser(value), do: value
          #{kind} browser(value, _opts, _extra), do: value

          pipeline :browser do
            plug Plug.Head
          end

          def call_existing, do: {browser(:one), browser(:three, [], [])}
        end
        """

        Code.compile_string(source)

        assert router.call_existing() == {:one, :three}
        assert router.browser(Plug.Test.conn(:head, "/"), []).method == "GET"
      end
    end

    test "rejects names that conflict with functions or macros generated by default arguments", %{
      module: module
    } do
      for kind <- [:def, :defp, :defmacro, :defmacrop] do
        router = module.()

        source = """
        defmodule #{inspect(router)} do
          use Combo.Router

          #{kind} browser(conn, _opts, _extra \\\\ []), do: conn

          pipeline :browser do
          end
        end
        """

        error = assert_raise CompileError, fn -> Code.compile_string(source) end

        assert error.description ==
                 "cannot declare pipeline :browser " <>
                   "because browser/2 is already defined in #{inspect(router)}"
      end
    end

    test "rejects names that conflict with imported functions or macros", %{module: module} do
      error =
        assert_raise CompileError, fn ->
          defmodule module.() do
            use Combo.Router
            import Combo.Conn, only: [accepts: 2]

            pipeline :accepts do
            end
          end
        end

      assert error.description ==
               "cannot declare pipeline :accepts because accepts/2 is already imported from Combo.Conn"

      error =
        assert_raise CompileError, fn ->
          defmodule module.() do
            use Combo.Router

            pipeline :raise do
            end
          end
        end

      assert error.description ==
               "cannot declare pipeline :raise because raise/2 is already imported from Kernel"
    end

    test "allows names excluded from imports", %{module: module} do
      router = module.()

      defmodule router do
        use Combo.Router
        import Kernel, except: [div: 2, raise: 2], warn: false

        pipeline :div do
        end

        pipeline :raise do
        end
      end

      assert function_exported?(router, :div, 2)
      assert function_exported?(router, :raise, 2)
    end
  end

  describe "pipeline/2 compilation" do
    test "allows declarations generated by macros", %{module: module} do
      router = module.()

      defmodule router do
        use Combo.Router
        import PipelineMacros

        build_pipeline()
      end

      assert function_exported?(router, :browser, 2)
    end

    test "allows names supplied by variables and module attributes", %{module: module} do
      router = module.()

      defmodule router do
        use Combo.Router

        @name :browser
        pipeline @name do
        end

        for name <- [:api, :admin] do
          pipeline name do
          end
        end
      end

      conn = Plug.Test.conn(:get, "/")
      assert router.browser(conn, []) == conn
      assert router.api(conn, []) == conn
      assert router.admin(conn, []) == conn
    end

    test "evaluates the name expression only once", %{module: module} do
      defmodule module.() do
        use Combo.Router

        pipeline send(self(), :browser) do
        end
      end

      assert_received :browser
      refute_received :browser
    end
  end

  describe "pipeline/2 execution" do
    test "returns the connection unchanged when empty", %{module: module} do
      router = module.()

      defmodule router do
        use Combo.Router

        pipeline :browser do
        end
      end

      conn = Plug.Test.conn(:get, "/")

      assert router.browser(conn, []) == conn
    end

    test "executes plugs in declaration order", %{module: module} do
      router = module.()

      defmodule router do
        use Combo.Router

        pipeline :browser do
          plug :record_step, :first
          plug :record_step, :second
          plug :record_step, :third
        end

        defp record_step(conn, step) do
          assign(conn, :steps, Map.get(conn.assigns, :steps, []) ++ [step])
        end
      end

      conn = router.browser(Plug.Test.conn(:get, "/"), [])

      assert conn.assigns.steps == [:first, :second, :third]
    end

    test "stops executing plugs when the connection is halted", %{module: module} do
      router = module.()

      defmodule router do
        use Combo.Router

        pipeline :browser do
          plug :stop
          plug :after_halt
        end

        defp stop(conn, _opts), do: halt(conn)
        defp after_halt(conn, _opts), do: assign(conn, :after_halt, true)
      end

      conn = router.browser(Plug.Test.conn(:get, "/"), [])

      assert conn.halted
      refute conn.assigns[:after_halt]
    end

    test "wraps errors raised by plugs", %{module: module} do
      router = module.()

      defmodule router do
        use Combo.Router

        pipeline :browser do
          plug :crash
        end

        defp crash(_conn, _opts), do: raise("plug failed")
      end

      conn = Plug.Test.conn(:get, "/")

      error = assert_raise Plug.Conn.WrapperError, fn -> router.browser(conn, []) end

      assert error.conn == conn
      assert error.kind == :error
      assert error.reason == RuntimeError.exception("plug failed")
    end

    test "preserves existing wrapper errors", %{module: module} do
      router = module.()

      defmodule router do
        use Combo.Router

        pipeline :browser do
          plug :crash
        end

        defp crash(conn, _opts), do: raise(conn.assigns.error)
      end

      conn = Plug.Test.conn(:get, "/")

      original = %Plug.Conn.WrapperError{
        conn: conn,
        kind: :error,
        reason: RuntimeError.exception("plug failed"),
        stack: []
      }

      conn = Plug.Conn.assign(conn, :error, original)
      error = assert_raise Plug.Conn.WrapperError, fn -> router.browser(conn, []) end

      assert error == original
    end
  end

  describe "plug/2 validation" do
    test "rejects declarations outside a module" do
      source = """
      import Combo.Router, only: [plug: 2]
      plug :accepts, ["json"]
      """

      error = assert_raise CompileError, fn -> Code.compile_string(source, "routing.ex") end

      assert error.file == "routing.ex"
      assert error.line == 2

      assert error.description ==
               "cannot declare plug :accepts because it must be declared inside a pipeline"
    end

    test "rejects declarations inside a function", %{module: module} do
      error =
        assert_raise CompileError, fn ->
          defmodule module.() do
            use Combo.Router

            def foo do
              plug :accepts, ["json"]
            end
          end
        end

      assert error.description ==
               "cannot declare plug :accepts because it must be declared inside a pipeline"

      error =
        assert_raise CompileError, fn ->
          defmodule module.() do
            use Combo.Router

            defp foo do
              plug :accepts, ["json"]
            end
          end
        end

      assert error.description ==
               "cannot declare plug :accepts because it must be declared inside a pipeline"
    end

    test "rejects declarations inside a macro", %{module: module} do
      error =
        assert_raise CompileError, fn ->
          defmodule module.() do
            use Combo.Router

            defmacro foo do
              plug :accepts, ["json"]
            end
          end
        end

      assert error.description ==
               "cannot declare plug :accepts because it must be declared inside a pipeline"

      error =
        assert_raise CompileError, fn ->
          defmodule module.() do
            use Combo.Router

            defmacrop foo do
              plug :accepts, ["json"]
            end
          end
        end

      assert error.description ==
               "cannot declare plug :accepts because it must be declared inside a pipeline"
    end

    test "rejects declarations at the router root", %{module: module} do
      error =
        assert_raise CompileError, fn ->
          defmodule module.() do
            use Combo.Router
            alias Plug.Session, as: Session

            plug Session, store: :cookie, key: "session"
          end
        end

      assert error.description ==
               "cannot declare plug Plug.Session because it must be declared inside a pipeline"
    end

    test "rejects declarations inside a scope", %{module: module} do
      error =
        assert_raise CompileError, fn ->
          defmodule module.() do
            use Combo.Router

            scope "/admin" do
              plug :accepts, ["json"]
            end
          end
        end

      assert error.description ==
               "cannot declare plug :accepts because it must be declared inside a pipeline"
    end

    test "rejects declarations after a pipeline", %{module: module} do
      error =
        assert_raise CompileError, fn ->
          defmodule module.() do
            use Combo.Router

            pipeline :browser do
              plug Plug.Head
            end

            plug Plug.MethodOverride
          end
        end

      assert error.description ==
               "cannot declare plug Plug.MethodOverride because it must be declared inside a pipeline"
    end

    test "rejects names that are not atoms", %{module: module} do
      error =
        assert_raise CompileError, fn ->
          defmodule module.() do
            use Combo.Router

            pipeline :browser do
              plug "fetch_session"
            end
          end
        end

      assert error.description ==
               ~s(cannot declare plug "fetch_session" because it is not an atom)
    end
  end

  describe "plug/2 compilation" do
    test "allows plugs supplied by variables and module attributes", %{module: module} do
      router = module.()

      defmodule router do
        use Combo.Router

        @head_plug Plug.Head
        function_plug = :record_method

        pipeline :browser do
          plug @head_plug
          plug function_plug
        end

        defp record_method(conn, _opts), do: assign(conn, :method, conn.method)
      end

      conn = router.browser(Plug.Test.conn(:head, "/"), [])

      assert conn.assigns.method == "GET"
    end

    test "allows dynamically generated options", %{module: module} do
      router = module.()

      defmodule router do
        use Combo.Router

        @formats ~w(html json)

        pipeline :browser do
          plug :record_options, Enum.map(@formats, &String.upcase/1)
        end

        defp record_options(conn, opts), do: assign(conn, :options, opts)
      end

      conn = router.browser(Plug.Test.conn(:get, "/"), [])

      assert conn.assigns.options == ["HTML", "JSON"]
    end

    test "evaluates the plug and options expressions only once", %{module: module} do
      router = module.()

      defmodule router do
        use Combo.Router

        pipeline :browser do
          plug send(self(), :record_options), send(self(), :options)
        end

        defp record_options(conn, opts), do: assign(conn, :options, opts)
      end

      assert_received :record_options
      assert_received :options

      conn = router.browser(Plug.Test.conn(:get, "/"), [])
      assert conn.assigns.options == :options

      refute_received :record_options
      refute_received :options
    end
  end

  test "does not invoke pipelines at root" do
    conn = call(Router, :get, "/root")
    assert conn.assigns[:stack] == nil
  end

  test "invokes pipelines per scope" do
    conn = call(Router, :get, "/browser/root")
    assert conn.assigns[:stack] == ["browser"]
  end

  test "invokes pipelines in a nested scope" do
    conn = call(Router, :get, "/browser/api/root")
    assert conn.assigns[:stack] == ["api", "browser"]
  end

  test "invokes multiple pipelines" do
    conn = call(Router, :get, "/browser-api/root")
    assert conn.assigns[:stack] == ["api", "browser"]
  end

  test "halts on pipeline multiple pipelines" do
    conn = call(Router, :get, "/stop")
    assert conn.halted
    assert conn.status == 200
    assert conn.resp_body == "stop"
  end

  test "wraps failures on call" do
    assert_raise Plug.Conn.WrapperError, fn ->
      call(Router, :get, "/route_that_crashes")
    end
  end

  test "merge parameters before invoking pipelines" do
    conn = call(Router, :get, "/browser/hello")
    assert conn.assigns[:params] == %{"id" => "hello"}
  end

  test "duplicate pipe_through's raises", %{module: module} do
    assert_raise ArgumentError, ~r{duplicate pipe_through for :browser}, fn ->
      defmodule module.() do
        use Support.Router, otp_app: :combo

        pipeline :browser do
        end

        scope "/" do
          pipe_through [:browser, :auth]
          pipe_through [:browser]
        end
      end
    end

    assert_raise ArgumentError, ~r{duplicate pipe_through for :browser}, fn ->
      defmodule module.() do
        use Support.Router, otp_app: :combo

        pipeline :browser do
        end

        scope "/" do
          pipe_through [:browser]

          scope "/nested" do
            pipe_through [:browser]
          end
        end
      end
    end
  end

  describe "pipe_through/1" do
    test "can't be defined outside scopes", %{module: module} do
      assert_raise CompileError, ~r"expected pipe_through to be defined inside a scope", fn ->
        defmodule module.() do
          use Support.Router

          pipe_through []
        end
      end
    end

    test "accepts all pipe forms, including pipelines and plugs", %{module: module} do
      router = module.()

      defmodule router do
        use Combo.Router
        alias __MODULE__, as: PassThroughRouter

        def push_stack(conn, value) do
          assign(conn, :stack, [value | conn.assigns[:stack] || []])
        end

        def function_plug(conn, opts) do
          PassThroughRouter.push_stack(conn, {:function_plug, opts})
        end

        defmodule ModulePlug do
          def init(opts), do: opts

          def call(conn, opts) do
            PassThroughRouter.push_stack(conn, {:module_plug, opts})
          end
        end

        pipeline :pipeline1 do
          plug :push_stack, :pipeline1
        end

        scope "/" do
          pipe_through [
            :pipeline1,
            :function_plug,
            {:function_plug, []},
            {:function_plug, [:opt1]},
            ModulePlug,
            {ModulePlug, []},
            {ModulePlug, [:opt2]}
          ]

          get "/hello", SampleController, :index
        end
      end

      conn = call(router, :get, "/hello")

      assert Enum.reverse(conn.assigns[:stack]) == [
               :pipeline1,
               {:function_plug, []},
               {:function_plug, []},
               {:function_plug, [:opt1]},
               {:module_plug, []},
               {:module_plug, []},
               {:module_plug, [:opt2]}
             ]
    end
  end
end
