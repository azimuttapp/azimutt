defmodule AzimuttWeb.EndpointTest do
  # not async: it changes env variables and the application config
  use AzimuttWeb.ConnCase, async: false
  import ExUnit.CaptureIO

  @env %{"PHX_HOST" => "azimutt.local", "PORT" => "4000", "SECRET_KEY_BASE" => "secret", "DATABASE_URL" => "postgresql://localhost/azimutt", "FILE_STORAGE_ADAPTER" => "local"}

  setup do
    names = ["PHX_SCHEME" | Map.keys(@env)]
    env = Map.new(names, fn name -> {name, System.get_env(name)} end)
    scheme = Azimutt.config(:scheme)

    on_exit(fn ->
      System.put_env(env)
      Azimutt.set_config(:scheme, scheme)
    end)
  end

  describe "PHX_SCHEME" do
    test "uses https by default", %{conn: conn} do
      config = runtime_config(nil)
      assert [host: "azimutt.local", port: 443, scheme: "https"] = config[AzimuttWeb.Endpoint][:url]
      assert "path=/; secure; HttpOnly; SameSite=None" = session_cookie_attributes(conn, config)
    end

    test "can be set to https", %{conn: conn} do
      config = runtime_config("https")
      assert [host: "azimutt.local", port: 443, scheme: "https"] = config[AzimuttWeb.Endpoint][:url]
      assert "path=/; secure; HttpOnly; SameSite=None" = session_cookie_attributes(conn, config)
    end

    test "allows to use http", %{conn: conn} do
      config = runtime_config("http")
      assert [host: "azimutt.local", port: 4000, scheme: "http"] = config[AzimuttWeb.Endpoint][:url]
      assert "path=/; HttpOnly; SameSite=Lax" = session_cookie_attributes(conn, config)
    end

    test "fails on invalid values" do
      assert_raise RuntimeError, ~r/PHX_SCHEME is invalid: 'ftp', expected values: http or https/, fn -> runtime_config("ftp") end
      assert_raise RuntimeError, ~r/PHX_SCHEME is invalid: ''/, fn -> runtime_config("") end
    end
  end

  # the config used by the Docker image on startup
  defp runtime_config(scheme) do
    System.put_env(Map.put(@env, "PHX_SCHEME", scheme))
    {config, _output} = with_io(fn -> Config.Reader.read!("config/runtime.exs", env: :prod) end)
    config[:azimutt]
  end

  defp session_cookie_attributes(conn, config) do
    Azimutt.set_config(:scheme, config[:scheme])
    conn = conn |> get(Routes.user_session_path(conn, :new))
    assert html_response(conn, 200)
    [cookie] = conn |> get_resp_header("set-cookie") |> Enum.filter(&String.starts_with?(&1, "_azimutt_key="))
    cookie |> String.split("; ", parts: 2) |> List.last()
  end
end
