defmodule AzimuttWeb.UserOauthControllerTest do
  # not async: GitHub answers are defined in the application config
  use AzimuttWeb.ConnCase, async: false
  alias Azimutt.Accounts
  import Azimutt.AccountsFixtures

  @remember_me_cookie "_azimutt_web_user_remember_me"
  @days 24 * 60 * 60

  setup do
    previous = Application.get_env(:ueberauth, Ueberauth.Strategy.Github.OAuth)
    Application.put_env(:ueberauth, Ueberauth.Strategy.Github.OAuth, client_id: "id", client_secret: "secret")

    on_exit(fn ->
      Application.delete_env(:oauth2, :adapter)

      if previous,
        do: Application.put_env(:ueberauth, Ueberauth.Strategy.Github.OAuth, previous),
        else: Application.delete_env(:ueberauth, Ueberauth.Strategy.Github.OAuth)
    end)
  end

  describe "GitHub login" do
    test "keeps new users logged in when they reopen their browser", %{conn: conn} do
      conn = conn |> github_login("new@mail.com")
      assert redirected_to(conn) == "/home"
      assert conn.resp_cookies[@remember_me_cookie].max_age == 60 * @days

      {:ok, user} = Accounts.get_user_by_email("new@mail.com")
      assert conn |> reopen_browser() |> current_user_id() == user.id
    end

    test "keeps existing users logged in when they reopen their browser", %{conn: conn} do
      user = user_fixture(%{email: "existing@mail.com"})

      # the first login links the account, the next ones find it by its GitHub id
      for _ <- 1..2 do
        conn = conn |> github_login(user.email)
        assert redirected_to(conn) == "/home"
        assert conn.resp_cookies[@remember_me_cookie].max_age == 60 * @days
        assert conn |> reopen_browser() |> current_user_id() == user.id
      end
    end

    test "is forgotten on logout", %{conn: conn} do
      logged_in = conn |> github_login("new@mail.com")
      logged_out = logged_in |> get("/logout")
      assert logged_out.resp_cookies[@remember_me_cookie].max_age == 0
      assert logged_out |> reopen_browser() |> current_user_id() == nil

      # the token is deleted, so the cookie is useless even if it was copied before
      assert logged_in |> reopen_browser() |> current_user_id() == nil
    end

    test "writes no cookie when it fails", %{conn: conn} do
      user = user_fixture(%{email: "existing@mail.com"})
      conn = conn |> github_login(user.email, verified: false)
      assert redirected_to(conn) == "/"
      refute Map.has_key?(conn.resp_cookies, @remember_me_cookie)
      assert conn |> reopen_browser() |> current_user_id() == nil
    end
  end

  # the whole flow with fake answers from GitHub
  defp github_login(conn, email, opts \\ []) do
    Application.put_env(:oauth2, :adapter, fn env ->
      body =
        case URI.parse(env.url).path do
          "/login/oauth/access_token" -> %{access_token: "token", token_type: "bearer", scope: "user:email"}
          "/user" -> %{id: 1234, login: "octocat", name: "Octocat", avatar_url: "https://mail.com/octocat.png"}
          "/user/emails" -> [%{email: email, primary: true, verified: Keyword.get(opts, :verified, true)}]
        end

      {:ok, %{env | status: 200, headers: [{"content-type", "application/json"}], body: Jason.encode!(body)}}
    end)

    conn = conn |> get("/auth/github")
    %{"state" => state} = conn |> redirected_to() |> URI.parse() |> Map.get(:query) |> URI.decode_query()
    conn |> get("/auth/github/callback", %{"code" => "code", "state" => state})
  end

  # browsers drop cookies without max age when they are closed, the session is one of them
  defp reopen_browser(conn) do
    conn.resp_cookies
    |> Enum.filter(fn {_name, cookie} -> Map.get(cookie, :max_age, 0) > 0 end)
    |> Enum.reduce(build_conn(), fn {name, cookie}, acc -> acc |> put_req_cookie(name, cookie.value) end)
  end

  defp current_user_id(conn) do
    user = get(conn, "/login").assigns.current_user
    user && user.id
  end
end
