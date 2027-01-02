defmodule AzimuttWeb.UserOauthController do
  use AzimuttWeb, :controller
  plug Ueberauth
  require Logger
  alias Azimutt.Accounts
  alias Azimutt.Utils.Result
  alias AzimuttWeb.UserAuth
  import AzimuttWeb.Utils.ControllerHelpers, only: [registration_disabled_message: 0, to_message: 1]
  action_fallback AzimuttWeb.FallbackController

  # credo:disable-for-lines:4 Credo.Check.Readability.MaxLineLength
  # [azimutt] [2023-08-01 13:40:42] Request: GET /auth/github/callback?error=access_denied&error_description=The+user+has+denied+your+application+access.&error_uri=https%3A%2F%2Fdocs.github.com%2Fapps%2Fmanaging-oauth-apps%2Ftroubleshooting-authorization-request-errors%2F%23access-denied&state=JDV1k7-5HFFIqIQyzBDLhbOx
  # [azimutt] [2023-08-01 13:40:42] ** (exit) an exception was raised:
  # [azimutt] [2023-08-01 13:40:42]     ** (KeyError) key :ueberauth_auth not found in: %{current_user: nil, ueberauth_failure: %Ueberauth.Failure{provider: :github, strategy: Ueberauth.Strategy.Github, errors: [%Ueberauth.Failure.Error{message_key: "csrf_attack", message: "Cross-Site Request Forgery attack"}]}}
  # [azimutt] [2023-08-01 13:40:42]         (azimutt 2.0.1690438976) lib/azimutt_web/controllers/user_oauth_controller.ex:16: AzimuttWeb.UserOauthController.callback/2
  def callback(conn, %{"provider" => "github"}) do
    if !conn.assigns[:ueberauth_auth] && conn.assigns[:ueberauth_failure] do
      callback(conn, conn.assigns.ueberauth_failure.errors)
    end

    now = DateTime.utc_now()
    auth_info = conn.assigns.ueberauth_auth
    provider = auth_info.provider |> Atom.to_string()
    provider_uid = auth_info.uid |> Integer.to_string()
    user = auth_info.extra.raw_info.user

    primary_email = user["emails"] |> Enum.find(fn e -> e["primary"] end) |> Result.from_nillable()
    email_verified = primary_email |> Result.exists(fn e -> e["verified"] end)
    email_address = primary_email |> Result.map(fn e -> e["email"] end) |> Result.or_else(nil)

    user_params = %{
      name: user["name"] || user["login"],
      email: email_address,
      provider: provider,
      provider_uid: provider_uid,
      provider_data: to_map(auth_info),
      avatar: user["avatar_url"],
      github_username: user["login"],
      twitter_username: user["twitter_username"],
      confirmed_at: if(email_verified, do: now, else: nil)
    }

    profile_params = %{
      company: user["company"],
      location: user["location"],
      description: user["bio"]
    }

    previous = Accounts.get_user_by_email(email_address) |> Result.or_else(nil)

    # FIXME: create a unique key (provider, provider_uid) => needs heroku provider_uid
    Accounts.get_user_by_provider(provider, provider_uid)
    |> Result.tap(fn user -> user |> Accounts.set_user_provider(user_params, now) end)
    |> Result.flat_map_error(fn _ -> link_by_email(user_params, email_verified, now) end)
    |> case do
      {:error, :not_found} ->
        Accounts.register_github_user(user_params, profile_params, UserAuth.get_attribution(conn), now)
        |> Result.tap(fn user ->
          if !user.confirmed_at, do: Accounts.send_email_confirmation(user, &Routes.user_confirmation_url(conn, :confirm, &1))
        end)

      result ->
        result
    end
    |> case do
      {:ok, user} ->
        # no "Remember me" checkbox with GitHub, so always keep users logged in
        conn |> warn_password_removed(previous, user) |> UserAuth.login_user_and_redirect(user, provider, %{"remember_me" => "true"})

      # registration failed: show the actual reason instead of crashing (ex: Stripe customer creation failing)
      {:error, err} ->
        Logger.error("Can't register #{provider} user #{email_address}: #{inspect(err)}")
        conn |> put_flash(:error, error_message(err)) |> redirect(to: Routes.website_path(conn, :index))
    end
  end

  def callback(conn, params) do
    Logger.error("Unhandled auth callback: #{inspect(params)}")
    conn |> put_flash(:error, "Authentication failed") |> redirect(to: Routes.website_path(conn, :index))
  end

  defp warn_password_removed(conn, previous, user) do
    if previous && previous.id == user.id && previous.hashed_password && !user.hashed_password do
      # the editor doesn't show flash messages, so go to the dashboard instead of the requested page
      conn
      |> delete_session(:user_return_to)
      |> put_flash(
        :warn,
        "Your email was not confirmed: GitHub confirmed it, and your previous password and API tokens were removed for your security. You can set new ones in your settings."
      )
    else
      conn
    end
  end

  # an existing account can be used only if the provider verified the email
  defp link_by_email(user_params, email_verified, now) do
    Accounts.get_user_by_email(user_params[:email])
    |> Result.flat_map(fn user -> if email_verified, do: Accounts.link_user_provider(user, user_params, now), else: {:error, :email_not_verified} end)
  end

  defp error_message(:email_not_verified),
    do: "An Azimutt account already exists with this email, please verify it on GitHub or login with your password."

  defp error_message(:registration_disabled), do: registration_disabled_message()

  defp error_message({kind, message}) when kind in [:stripe, :organization],
    do: "#{message}. Your account was not created, please retry in a few minutes or contact #{Azimutt.config(:support_email)} if it persists."

  defp error_message(%Ecto.Changeset{} = changeset),
    do: "Your account can't be created: #{to_message(changeset)}."

  defp error_message(_err), do: "Authentication failed"

  defp to_map(%Ueberauth.Auth{} = data) do
    data.extra.raw_info.user
  end
end
