# Why have this in `azimutt_web/controllers`???
defmodule AzimuttWeb.UserAuth do
  @moduledoc "base auth module generate by `mix phx.gen.auth`"
  import Plug.Conn
  import Phoenix.Controller
  alias Azimutt.Accounts
  alias Azimutt.Accounts.UserAuthToken
  alias Azimutt.CleverCloud
  alias Azimutt.Heroku
  alias Azimutt.Tracking
  alias Azimutt.Utils.Result
  alias AzimuttWeb.Router.Helpers, as: Routes

  @seconds 1
  @minutes 60 * @seconds
  @hours 60 * @minutes
  @days 24 * @hours

  # Make the remember me cookie valid for 60 days.
  # If you want bump or reduce this value, also change
  # the token expiry itself in UserToken.
  @remember_me_cookie "_azimutt_web_user_remember_me"
  @remember_me_options [sign: true, max_age: 60 * @days, same_site: "Lax"]

  # cf https://www.clever-cloud.com/doc/extend/add-ons-api/#sso, same_site should be None to allow iframe cookies
  @clever_cloud_cookie "_azimutt_clever_cloud_sso"
  @clever_cloud_options [sign: true, max_age: 90 * @minutes, same_site: "None", secure: true]

  # cf https://devcenter.heroku.com/articles/add-on-single-sign-on
  @heroku_cookie "_azimutt_heroku_sso"
  @heroku_options [sign: true, max_age: 90 * @minutes, same_site: "Lax"]

  @attribution_cookie "_azimutt_attribution"
  @attribution_options [sign: true, max_age: 30 * @days, same_site: "Lax"]
  # referers that are NOT real traffic sources: self-hosted/local Azimutt instances on private
  # networks (RFC1918), loopback and link-local. These made up ~99% of attribution events.
  @internal_referer_regex ~r{^https?://(localhost|\[?::1\]?|127\.|10\.|192\.168\.|169\.254\.|172\.(1[6-9]|2[0-9]|3[01])\.)}i

  @doc """
  Logs the user in.

  It renews the session ID and clears the whole session
  to avoid fixation attacks. See the renew_session
  function to customize this behaviour.

  It also sets a `:live_socket_id` key in the session,
  so LiveView sessions are identified and automatically
  disconnected on log out. The line can be safely removed
  if you are not using LiveView.
  """
  def login_user_and_redirect(conn, user, method, params \\ %{}) do
    conn
    |> login_user(user, method, params)
    |> redirect_after_login()
  end

  def login_user(conn, user, method, params \\ %{}) do
    Tracking.user_login(user, method)
    token = Accounts.generate_user_session_token(user)
    user_return_to = get_session(conn, :user_return_to)

    conn
    |> renew_session()
    |> put_session(:user_token, token)
    |> put_session(:live_socket_id, "users_sessions:#{Base.url_encode64(token)}")
    |> put_session(:user_return_to, user_return_to)
    |> delete_resp_cookie(@attribution_cookie)
    |> maybe_write_remember_me_cookie(token, params)
  end

  def redirect_after_login(conn) do
    conn |> redirect(to: get_session(conn, :user_return_to) || Routes.user_dashboard_path(conn, :index))
  end

  defp maybe_write_remember_me_cookie(conn, token, %{"remember_me" => "true"}) do
    put_resp_cookie(conn, @remember_me_cookie, token, @remember_me_options)
  end

  defp maybe_write_remember_me_cookie(conn, _token, _params) do
    conn
  end

  # This function renews the session ID and erases the whole
  # session to avoid fixation attacks. If there is any data
  # in the session you may want to preserve after log in/log out,
  # you must explicitly fetch the session data before clearing
  # and then immediately set it after clearing, for example:
  #
  #     defp renew_session(conn) do
  #       preferred_locale = get_session(conn, :preferred_locale)
  #
  #       conn
  #       |> configure_session(renew: true)
  #       |> clear_session()
  #       |> put_session(:preferred_locale, preferred_locale)
  #     end
  #
  defp renew_session(conn) do
    conn
    |> configure_session(renew: true)
    |> clear_session()
  end

  @doc """
  Logs the user out.

  It clears all session data for safety. See renew_session.
  """
  def log_out_user(conn) do
    user_token = get_session(conn, :user_token)
    user_token && Accounts.delete_session_token(user_token)

    if live_socket_id = get_session(conn, :live_socket_id) do
      AzimuttWeb.Endpoint.broadcast(live_socket_id, "disconnect", %{})
    end

    conn
    |> renew_session()
    |> delete_resp_cookie(@remember_me_cookie)
    |> delete_resp_cookie(@clever_cloud_cookie)
    |> delete_resp_cookie(@heroku_cookie)
    |> delete_resp_cookie(@attribution_cookie)
    |> redirect(to: Routes.website_path(conn, :index))
  end

  @doc """
  Authenticates the user by looking into the session
  and remember me token.

  With the `auth_token: true` option, it also accepts the `auth-token` header (for the API only, not for the website).
  """
  def fetch_current_user(conn, opts) do
    auth_token = if(opts[:auth_token], do: get_auth_token(conn), else: nil)
    {user_token, conn} = ensure_user_token(conn)

    user =
      cond do
        auth_token -> Accounts.get_user_by_auth_token(auth_token, DateTime.utc_now())
        user_token -> Accounts.get_user_by_session_token(user_token)
        true -> {:ok, nil}
      end
      |> Result.or_else(nil)

    user = user |> Azimutt.Repo.preload([:profile, members: [organization: [:projects, :clever_cloud_resource, :heroku_resource]]])

    conn |> assign(:current_user, user)
  end

  defp unauthenticated_message(conn) do
    cond do
      conn.query_params["auth-token"] -> "The `auth-token` is not accepted in the url anymore, send it as a request header"
      conn.assigns[:unconfirmed_user] -> "Please confirm your email to use the API"
      true -> "User not authenticated, go to #{Azimutt.config(:host)} to login"
    end
  end

  # only from headers: urls are kept in browser history, logs and analytics
  defp get_auth_token(conn), do: conn |> get_req_header("auth-token") |> Enum.find(&UserAuthToken.valid?/1)

  @doc """
  CSRF protection for the API: changes authenticated with cookies must come from this instance.
  Browsers always send the `origin` header on cross-origin changes. Calls using the `auth-token` header are not concerned.
  """
  def protect_api_from_forgery(conn, _opts) do
    origin = conn |> get_req_header("origin") |> List.first()

    if conn.method in ["GET", "HEAD", "OPTIONS"] || origin == nil || conn.assigns[:current_user] == nil || get_auth_token(conn) != nil ||
         same_origin?(conn, origin) do
      conn
    else
      conn |> put_error_api(:forbidden, "Cross-origin changes need an auth-token header")
    end
  end

  # `sec-fetch-site` is set by the browser, it works even when a reverse proxy changes the host
  defp same_origin?(conn, origin),
    do: get_req_header(conn, "sec-fetch-site") == ["same-origin"] || URI.parse(origin).host in [conn.host, AzimuttWeb.Endpoint.host()]

  @doc "For the API: users have to confirm their email when required, as on the website (see `enforce_user_requirements`)."
  def ignore_unconfirmed_user(conn, _opts), do: if(must_confirm_email?(conn.assigns[:current_user]), do: conn |> assign(:current_user, nil) |> assign(:unconfirmed_user, true), else: conn)

  defp must_confirm_email?(user) do
    user && !user.confirmed_at && Azimutt.config(:require_email_confirmation) && !Azimutt.config(:skip_email_confirmation) &&
      Date.compare(user.created_at, ~D[2023-04-19]) == :gt
  end

  defp ensure_user_token(conn) do
    if user_token = get_session(conn, :user_token) do
      {user_token, conn}
    else
      conn = fetch_cookies(conn, signed: [@remember_me_cookie])

      if user_token = conn.cookies[@remember_me_cookie] do
        {user_token, put_session(conn, :user_token, user_token)}
      else
        {nil, conn}
      end
    end
  end

  def redirect_if_user_is_authed(conn, _opts) do
    if conn.assigns[:current_user] do
      conn
      |> redirect(to: Routes.user_dashboard_path(conn, :index))
      |> halt()
    else
      conn
    end
  end

  def require_authed_user(conn, _opts) do
    if conn.assigns[:current_user] do
      conn |> enforce_user_requirements(%{})
    else
      conn
      |> maybe_store_return_to()
      |> put_flash(:info, "Please login before accessing the required page.")
      |> redirect(to: Routes.user_session_path(conn, :new))
      |> halt()
    end
  end

  # credo:disable-for-next-line Credo.Check.Refactor.CyclomaticComplexity
  def enforce_user_requirements(conn, _opts) do
    user = conn.assigns[:current_user]
    path = conn.request_path

    cond do
      !user ->
        conn

      must_confirm_email?(user) && !email_confirm_path?(conn, path) ->
        conn |> redirect(to: Routes.user_confirmation_path(conn, :new)) |> halt()

      user.onboarding && !Azimutt.config(:skip_onboarding_funnel) &&
        !onboarding_path?(conn, path) && !email_confirm_path?(conn, path) ->
        conn |> redirect(to: Routes.user_onboarding_path(conn, user.onboarding |> String.to_atom())) |> halt()

      true ->
        conn
    end
  end

  defp email_confirm_path?(conn, path), do: path |> String.starts_with?(Routes.user_confirmation_path(conn, :new))
  defp onboarding_path?(conn, path), do: path |> String.starts_with?(Routes.user_onboarding_path(conn, :index))

  def require_authed_user_api(conn, _opts) do
    if conn.assigns[:current_user] do
      conn
    else
      conn |> put_error_api(:unauthorized, unauthenticated_message(conn))
    end
  end

  def require_clever_cloud_basic_auth(conn, _opts),
    do: require_basic_auth(conn, "Clever Cloud", Azimutt.config(:clever_cloud_addon_id), Azimutt.config(:clever_cloud_password))

  def require_heroku_basic_auth(conn, _opts),
    do: require_basic_auth(conn, "Heroku", Azimutt.config(:heroku_addon_id), Azimutt.config(:heroku_password))

  defp require_basic_auth(conn, name, expected_user, expected_pass) do
    if expected_user && expected_pass do
      case Plug.BasicAuth.parse_basic_auth(conn) do
        {user, pass} ->
          if Plug.Crypto.secure_compare(user, expected_user) && Plug.Crypto.secure_compare(pass, expected_pass) do
            conn
          else
            conn |> put_error_api(:unauthorized, "Invalid credentials for #{name} basic auth")
          end

        :error ->
          conn |> put_error_api(:unauthorized, "Invalid or missing #{name} basic auth")
      end
    else
      conn |> put_error_api(:unauthorized, "#{name} basic auth not set up")
    end
  end

  # write @clever_cloud_cookie to make the specified resource accessible
  def clever_cloud_sso(conn, resource, user) do
    conn
    |> login_user(user, "clever_cloud")
    |> put_resp_cookie(@clever_cloud_cookie, %{resource_id: resource.id}, @clever_cloud_options)
  end

  # write @heroku_cookie to make the specified resource accessible
  def heroku_sso(conn, resource, user) do
    conn
    |> login_user(user, "heroku")
    |> put_resp_cookie(@heroku_cookie, %{resource_id: resource.id}, @heroku_options)
  end

  # read @clever_cloud_cookie and make resource available in conn
  def fetch_clever_cloud_resource(conn, _opts) do
    conn = fetch_cookies(conn, signed: [@clever_cloud_cookie])

    with {:ok, cookie} <- Result.from_nillable(conn.cookies[@clever_cloud_cookie]),
         {:ok, %CleverCloud.Resource{} = resource} <- CleverCloud.get_resource(cookie.resource_id) do
      {:ok, conn |> assign(:clever_cloud, resource)}
    end
    |> Result.or_else(conn)
  end

  # read @heroku_cookie and make resource available in conn
  def fetch_heroku_resource(conn, _opts) do
    conn = fetch_cookies(conn, signed: [@heroku_cookie])

    with(
      {:ok, cookie} <- Result.from_nillable(conn.cookies[@heroku_cookie]),
      {:ok, %Heroku.Resource{} = resource} <- Heroku.get_resource(cookie.resource_id),
      do: {:ok, conn |> assign(:heroku, resource)}
    )
    |> Result.or_else(conn)
  end

  def require_clever_cloud_resource(conn, _opts) do
    if conn.assigns[:clever_cloud] do
      conn
    else
      conn |> put_error_html(:forbidden, "403.html", "Please access this resource through Clever Cloud add-on SSO.")
    end
  end

  def require_heroku_resource(conn, _opts) do
    if conn.assigns[:heroku] do
      conn
    else
      conn |> put_error_html(:forbidden, "403.html", "Please access this resource through Heroku add-on SSO.")
    end
  end

  def require_admin_user(conn, _opts) do
    if conn.assigns[:current_user] && conn.assigns[:current_user].is_admin do
      conn
    else
      # TODO: can I render FallbackController {:error, :forbidden}?
      conn |> put_error_html(:forbidden, "403.html", "This section is for admins only.")
    end
  end

  def track_attribution(conn, _opts) do
    params =
      ["utm_source", "utm_medium", "utm_campaign", "utm_content", "utm_term", "ref", "via"]
      |> Enum.reduce(%{}, fn attr, acc ->
        value = conn.params[attr]
        if value != nil && value != "", do: acc |> Map.put(attr, value), else: acc
      end)

    referer =
      conn
      |> get_req_header("referer")
      |> Enum.filter(fn h -> !String.contains?(h, Azimutt.config(:host)) && !internal_referer?(h) end)
      |> List.first()

    headers = if referer != nil, do: %{"referer" => referer}, else: %{}
    attributes = params |> Map.merge(headers)

    # Record attribution only for the FIRST touch of an anonymous visitor: one event per visitor
    # (gated by the absence of the attribution cookie), and only real external traffic sources
    # (internal referers from self-hosted/local instances are filtered out above). Logged-in users
    # are not traffic sources, so they are skipped entirely.
    if conn.assigns.current_user == nil && map_size(attributes) > 0 && get_attribution(conn) == nil do
      details = attributes |> Map.put("path", conn.request_path) |> Tracking.hide_invitations()
      event = Tracking.attribution(conn.assigns.current_user, details)

      cookie =
        details
        |> Map.put("date", DateTime.utc_now())
        |> Map.put("event", event |> Result.map(fn e -> e.id end) |> Result.or_else(nil))

      conn |> put_resp_cookie(@attribution_cookie, cookie, @attribution_options)
    else
      conn
    end
  end

  defp internal_referer?(referer) when is_binary(referer), do: String.match?(referer, @internal_referer_regex)
  defp internal_referer?(_), do: false

  def get_attribution(conn) do
    conn = fetch_cookies(conn, signed: [@attribution_cookie])
    value = conn.cookies[@attribution_cookie]
    # legacy: attribution stored a list before, get the first item in this case
    if(is_list(value), do: hd(value), else: value)
  end

  defp put_error_html(conn, status, view, message) do
    conn
    |> put_status(status)
    |> put_view(AzimuttWeb.ErrorView)
    |> put_layout({AzimuttWeb.LayoutView, "empty.html"})
    |> put_root_layout({AzimuttWeb.LayoutView, "root_hfull.html"})
    |> render(view, message: message)
    |> halt()
  end

  defp put_error_api(conn, status, message) do
    conn
    |> put_status(status)
    |> put_view(AzimuttWeb.ErrorView)
    |> render("error.json", message: message)
    |> halt()
  end

  defp maybe_store_return_to(%{method: "GET"} = conn), do: conn |> put_session(:user_return_to, current_path(conn))
  defp maybe_store_return_to(conn), do: conn
end
