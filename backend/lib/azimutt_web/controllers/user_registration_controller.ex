defmodule AzimuttWeb.UserRegistrationController do
  use AzimuttWeb, :controller
  alias Azimutt.Accounts
  alias Azimutt.Accounts.User
  alias Azimutt.Services.RecaptchaSrv
  alias Azimutt.Utils.Mapx
  alias Azimutt.Utils.Result
  alias AzimuttWeb.UserAuth
  import AzimuttWeb.Utils.ControllerHelpers, only: [to_message: 1]
  action_fallback AzimuttWeb.FallbackController

  def new(conn, _params) do
    now = DateTime.utc_now()
    changeset = Accounts.change_user_registration(%{}, %User{}, now)
    render(conn, "new.html", changeset: changeset)
  end

  def create(conn, %{"user" => user_params} = params) do
    now = DateTime.utc_now()
    auth_method = "password"
    attrs = user_params |> Map.take(["name", "email", "password"]) |> Mapx.atomize() |> Map.put(:avatar, Faker.Avatar.image_url())

    user_result =
      RecaptchaSrv.validate(params["g-recaptcha-response"])
      |> Result.flat_map(fn _ -> Accounts.register_password_user(attrs, UserAuth.get_attribution(conn), now) end)

    case user_result do
      {:ok, user} ->
        Accounts.send_email_confirmation(user, &Routes.user_confirmation_url(conn, :confirm, &1))

        conn
        |> put_flash(
          :info,
          if Azimutt.config(:require_email_confirmation) && !Azimutt.config(:skip_email_confirmation) do
            "Azimutt account created, please check your emails to validate it and then access Azimutt."
          else
            "Welcome to Azimutt 🥳"
          end
        )
        |> UserAuth.login_user(user, auth_method)
        |> redirect(to: Routes.user_dashboard_path(conn, :index))

      {:error, %Ecto.Changeset{} = changeset} ->
        conn |> render("new.html", changeset: changeset)

      # anything else (organization creation, mostly Stripe, or recaptcha): no account has been created
      {:error, err} ->
        conn
        |> put_flash(:error, "#{to_message(err)}. Your account was not created, please retry in a few minutes or contact #{Azimutt.config(:support_email)} if it persists.")
        |> render("new.html", changeset: Accounts.change_user_registration(attrs, %User{}, now))
    end
  end
end
