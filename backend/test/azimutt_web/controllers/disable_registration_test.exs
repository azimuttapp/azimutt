defmodule AzimuttWeb.DisableRegistrationTest do
  use AzimuttWeb.ConnCase, async: false
  import Azimutt.AccountsFixtures
  import Azimutt.CleverCloudFixtures
  import Azimutt.HerokuFixtures
  import Azimutt.OrganizationsFixtures
  alias Azimutt.Accounts
  alias Azimutt.Accounts.User
  alias Azimutt.Organizations
  alias Azimutt.Organizations.Organization
  alias Azimutt.Organizations.OrganizationInvitation
  alias Azimutt.Repo
  alias Azimutt.Utils.Crypto
  alias AzimuttWeb.UserOauthController

  @salt "salt"
  @invited "invited@acme.test"
  @disabled "Registration is disabled on this instance"

  setup do
    # these tests need an instance without users, but the CI database has the seeds (rolled back after each test, as any change)
    Repo.query!("TRUNCATE users CASCADE")
    set_config(auth_password: true, skip_public_site: true, skip_onboarding_funnel: true, heroku_sso_salt: @salt, clever_cloud_sso_salt: @salt)
  end

  describe "by default" do
    test "anyone can create an account", %{conn: conn} do
      admin = user_fixture()
      assert conn |> get("/login") |> html_response(200) =~ ~s(href="/register")
      html = conn |> get("/register") |> html_response(200)
      assert html =~ ~s(action="/register")
      refute html =~ "readonly"

      assert conn |> register("new@acme.test") |> redirected_to() == "/home"
      assert conn |> github("github@acme.test") |> redirected_to() == "/home"
      assert conn |> heroku("heroku@acme.test") |> redirected_to() =~ "/heroku/resources/"
      assert conn |> clever_cloud("clever@acme.test") |> redirected_to() =~ "/clevercloud/resources/"
      assert emails() == ["clever@acme.test", "github@acme.test", "heroku@acme.test", "new@acme.test", admin.email] |> Enum.sort()
    end

    test "invitations are ignored on register", %{conn: conn} do
      invitation = invite(user_fixture())
      refute conn |> get("/register?invitation=#{invitation.id}") |> html_response(200) =~ @invited
      assert conn |> register("other@acme.test", invitation.id) |> redirected_to() == "/home"
    end

    test "members page works before the seats are computed, and doesn't change after", %{conn: conn} do
      set_config(organization_default_plan: "pro", instance_plans: ["pro"])
      admin = user_fixture()
      invitation = invite(admin)
      path = "/organizations/#{invitation.organization_id}/members"
      assert conn |> log_in_user(admin) |> get(path) |> html_response(200) =~ "You can invite more people"

      html = conn |> log_in_user(admin) |> get(path) |> html_response(200)
      assert html =~ "You are using more seats than allowed by your plan"
      refute html =~ "Send invite"
      refute html =~ "Link to register"
    end

    test "invalid registrations show errors", %{conn: conn} do
      assert conn |> register("bad") |> html_response(200) =~ "must have the @ sign and no spaces"
      assert_raise Phoenix.ActionClauseError, fn -> conn |> post("/register", %{}) end
    end
  end

  describe "when disabled" do
    setup do
      set_config(disable_registration: true)
    end

    test "the first account can be created with every method, but only the first", %{conn: conn} do
      for create <- [&register/2, &github/2, &heroku/2, &clever_cloud/2] do
        Repo.transaction(fn ->
          assert conn |> get("/login") |> html_response(200) =~ ~s(href="/register")
          assert conn |> get("/register") |> html_response(200) =~ ~s(action="/register")
          assert conn |> create.("first@acme.test") |> redirected_to()
          conn |> register("second@acme.test") |> assert_refused()
          assert emails() == ["first@acme.test"]
          Repo.rollback(:next)
        end)
      end
    end

    test "visitors can't create an account", %{conn: conn} do
      admin = user_fixture()
      html = conn |> get("/login") |> html_response(200)
      refute html =~ "/register"
      assert html =~ "Ask an organization owner to invite you"

      conn |> get("/register") |> assert_refused()
      conn |> register("new@acme.test") |> assert_refused()
      # no hint on existing accounts
      conn |> register(admin.email) |> assert_refused()
      conn |> heroku("new@acme.test") |> assert_refused()
      conn |> clever_cloud("new@acme.test") |> assert_refused()

      res = conn |> github("new@acme.test")
      assert redirected_to(res) == "/"
      assert Phoenix.Controller.get_flash(res, :error) =~ @disabled
      assert emails() == [admin.email]
    end

    test "existing users can still login", %{conn: conn} do
      user_fixture(%{email: "password@acme.test"})
      {heroku, clever_cloud} = {heroku_resource_fixture(), clever_cloud_resource_fixture()}

      set_config(disable_registration: false)
      conn |> github("github@acme.test")
      conn |> heroku("heroku@acme.test", heroku)
      conn |> clever_cloud("clever@acme.test", clever_cloud)
      set_config(disable_registration: true)
      nb_users = length(emails())

      assert conn |> post("/login", user: %{email: "password@acme.test", password: valid_user_password()}) |> redirected_to() == "/home"
      assert conn |> github("github@acme.test") |> redirected_to() == "/home"
      # first GitHub login of a user registered with a password
      assert conn |> github("password@acme.test", uid: 2) |> redirected_to() == "/home"
      assert conn |> heroku("heroku@acme.test", heroku) |> redirected_to() =~ "/heroku/resources/"
      assert conn |> clever_cloud("clever@acme.test", clever_cloud) |> redirected_to() =~ "/clevercloud/resources/"
      assert length(emails()) == nb_users
    end

    test "invited people can register from the invitation link", %{conn: conn} do
      invitation = invite(user_fixture())
      conn = conn |> get("/invitations/#{invitation.id}")
      assert redirected_to(conn) == "/login"
      assert conn |> get("/login") |> html_response(200) =~ ~s(href="/register?invitation=#{invitation.id}")
      html = conn |> get("/register?invitation=#{invitation.id}") |> html_response(200)
      assert html =~ ~s(action="/register?invitation=#{invitation.id}")
      assert html =~ ~s(value="#{@invited}")

      conn = conn |> register(@invited, invitation.id)
      assert redirected_to(conn) == "/invitations/#{invitation.id}"
      assert conn |> get("/invitations/#{invitation.id}") |> html_response(200) =~ "Join some name"
      assert conn |> patch("/invitations/#{invitation.id}/accept") |> redirected_to() == "/organizations/#{invitation.organization_id}"

      # the invitation can't be used again
      build_conn() |> get("/register?invitation=#{invitation.id}") |> assert_refused()
    end

    test "the invitation link can have query parameters", %{conn: conn} do
      invitation = invite(user_fixture())
      conn = conn |> get("/invitations/#{invitation.id}?utm_source=mail")
      assert conn |> get("/login") |> html_response(200) =~ ~s(href="/register?invitation=#{invitation.id}")
      conn = conn |> post("/register?invitation=#{invitation.id}", user: %{name: "New", email: @invited, password: valid_user_password()})
      assert redirected_to(conn) == "/invitations/#{invitation.id}"
    end

    test "expired invitations are not shown as registration links and don't use seats", %{conn: conn} do
      set_config(organization_default_plan: "team", instance_plans: ["team"])
      admin = user_fixture()
      organization = organization_fixture(admin)
      expired = for _ <- 1..4, do: organization |> invitation_fixture(admin) |> Ecto.Changeset.change(expire_at: DateTime.add(DateTime.utc_now(), -60)) |> Repo.update!()
      pending = organization |> invitation_fixture(admin)
      # the plan is validated on the first call
      conn |> log_in_user(admin) |> get("/organizations/#{organization.id}/members")
      html = conn |> log_in_user(admin) |> get("/organizations/#{organization.id}/members") |> html_response(200)
      assert html =~ pending.id
      for invitation <- expired, do: refute(html =~ invitation.id)
      assert html =~ "3 remaining seats"
      assert html =~ "Send invite"
    end

    test "an expired invitation can't be accepted, even on the same day", %{conn: conn} do
      admin = user_fixture()
      user = user_fixture_invited()
      assert {"has expired", nil} = accept_expired(conn, admin, user)
      set_config(disable_registration: false)
      assert {"Join some name", %DateTime{}} = accept_expired(conn, admin, user)
    end

    test "the plan limit is checked on the server when inviting people", %{conn: conn} do
      set_config(instance_plans: ["free", "team"], organization_default_plan: "free")
      admin = user_fixture()
      organization = organization_fixture(admin)
      personal = Repo.get_by(Organization, created_by_id: admin.id, is_personal: true)
      invite = fn org, email -> conn |> log_in_user(admin) |> post("/organizations/#{org.id}/members", organization_invitation: %{sent_to: email}) end
      invited = fn -> OrganizationInvitation |> Repo.all() |> Enum.map(& &1.sent_to) |> Enum.sort() end

      assert invite.(organization, "a@acme.test") |> Phoenix.Controller.get_flash(:error) =~ "can't invite more people"

      set_config(organization_default_plan: "team")
      team = organization_fixture(admin)
      assert invite.(personal, "b@acme.test") |> Phoenix.Controller.get_flash(:error) =~ "can't invite more people"
      assert invited.() == []
      for i <- 1..4, do: assert(invite.(team, "#{i}@acme.test") |> Phoenix.Controller.get_flash(:info) =~ "Invited")
      assert invite.(team, "5@acme.test") |> Phoenix.Controller.get_flash(:error) =~ "can't invite more people"
      assert length(invited.()) == 4

      # the seats are read again from the database
      {:ok, team} = Organizations.get_organization(team.id, admin)
      {:ok, plan} = Organizations.get_organization_plan(team, admin)
      stale = %{team | members: [], invitations: [], plan_status: "manual", plan_seats: 100}
      assert {:error, :no_seat_left} = Organizations.create_limited_invitation(%{sent_to: "6@acme.test"}, & &1, stale, plan, admin, DateTime.utc_now())
      # not a member anymore
      assert {:error, :not_found} = Organizations.create_limited_invitation(%{sent_to: "6@acme.test"}, & &1, stale, plan, user_fixture_invited(), DateTime.utc_now())
      # other errors are still shown
      assert invite.(organization_fixture(admin), "") |> html_response(200) =~ "can&#39;t be blank"

      # not checked by default
      set_config(disable_registration: false)
      for org <- [organization, personal, team], do: assert(invite.(org, "c@acme.test") |> Phoenix.Controller.get_flash(:info) =~ "Invited")
    end

    test "an invitation is only for the invited email, and needs the link", %{conn: conn} do
      admin = user_fixture()
      invitation = invite(admin)
      conn |> register("other@acme.test", invitation.id) |> assert_refused()
      conn |> register(@invited) |> assert_refused()

      for id <- ["bad", Ecto.UUID.generate(), %{"a" => "b"}] do
        conn |> register(@invited, id) |> assert_refused()
      end

      # the email is not signed by the SSO
      conn |> heroku(@invited) |> assert_refused()
      conn |> clever_cloud(@invited) |> assert_refused()
      assert emails() == [admin.email]
    end

    test "invited people can register with GitHub only with a verified email", %{conn: conn} do
      admin = user_fixture()
      invite(admin)
      assert conn |> github(@invited, verified: false) |> Phoenix.Controller.get_flash(:error) =~ @disabled
      assert conn |> github("other@acme.test") |> Phoenix.Controller.get_flash(:error) =~ @disabled
      assert emails() == [admin.email]
      assert conn |> github(@invited) |> redirected_to() == "/home"
      assert Repo.get_by(User, email: @invited).confirmed_at
    end

    test "closed invitations can't be used", %{conn: conn} do
      admin = user_fixture()
      now = DateTime.utc_now()

      for changes <- [[expire_at: DateTime.add(now, -60)], [cancel_at: now], [refused_at: now], [accepted_at: now]] do
        invitation = invite(admin)
        invitation |> Ecto.Changeset.change(changes) |> Repo.update!()
        conn |> get("/register?invitation=#{invitation.id}") |> assert_refused()
        conn |> register(@invited, invitation.id) |> assert_refused()
        assert conn |> github(@invited) |> Phoenix.Controller.get_flash(:error) =~ @disabled
      end

      invitation = invite(admin)
      Organization |> Repo.get(invitation.organization_id) |> Organizations.delete_organization(now)
      conn |> register(@invited, invitation.id) |> assert_refused()
    end

    test "REQUIRE_EMAIL_ENDS_WITH still applies", %{conn: conn} do
      set_config(require_email_ends_with: "@corp.test")
      assert conn |> register("first@acme.test") |> html_response(200) =~ "must ends with"
      assert conn |> register("first@corp.test") |> redirected_to() == "/home"

      admin = Repo.get_by(User, email: "first@corp.test")
      assert conn |> register(@invited, invite(admin).id) |> html_response(200) =~ "must ends with"
      assert conn |> github(@invited) |> Phoenix.Controller.get_flash(:error) =~ "must ends with"
      # the suffix alone is not enough
      conn |> register("other@corp.test") |> assert_refused()
    end

    test "owners can invite people and copy the link without Stripe", %{conn: conn} do
      set_config(organization_default_plan: "pro", instance_plans: ["pro"])
      admin = user_fixture()
      invitation = invite(admin)
      html = conn |> log_in_user(admin) |> get("/organizations/#{invitation.organization_id}/members") |> html_response(200)
      assert html =~ "Send invite"
      assert html =~ "/invitations/#{invitation.id}"

      # seats saved as 1 when the plan has been validated
      html = conn |> log_in_user(admin) |> get("/organizations/#{invitation.organization_id}/members") |> html_response(200)
      assert html =~ "Send invite"
    end
  end

  defp set_config(values) do
    previous = values |> Enum.map(fn {key, _} -> {key, Application.fetch_env(:azimutt, key)} end)
    values |> Enum.each(fn {key, value} -> Application.put_env(:azimutt, key, value) end)

    on_exit(fn ->
      previous
      |> Enum.each(fn
        {key, {:ok, value}} -> Application.put_env(:azimutt, key, value)
        {key, :error} -> Application.delete_env(:azimutt, key)
      end)
    end)
  end

  defp emails, do: User |> Repo.all() |> Enum.map(& &1.email) |> Enum.sort()

  defp assert_refused(conn), do: assert(html_response(conn, 403) =~ @disabled)

  defp invite(admin), do: admin |> organization_fixture() |> invitation_fixture(admin)

  defp invitation_fixture(organization, admin) do
    {:ok, %OrganizationInvitation{} = invitation} =
      Organizations.create_organization_invitation(%{sent_to: @invited}, &"/invitations/#{&1}", organization.id, admin, DateTime.utc_now())

    invitation
  end

  defp user_fixture_invited do
    set_config(disable_registration: false)
    user = user_fixture(%{email: @invited})
    set_config(disable_registration: true)
    user
  end

  # returns what the invitation page shows, and when the invitation has been accepted
  defp accept_expired(conn, admin, user) do
    # a few microseconds ago, to be on the same day
    invitation = invite(admin) |> Ecto.Changeset.change(expire_at: DateTime.utc_now()) |> Repo.update!()
    html = conn |> log_in_user(user) |> get("/invitations/#{invitation.id}") |> html_response(200)
    conn |> log_in_user(user) |> patch("/invitations/#{invitation.id}/accept")
    {["has expired", "Join some name"] |> Enum.find(&(html =~ &1)), Repo.reload!(invitation).accepted_at}
  end

  defp register(conn, email, invitation_id \\ nil) do
    params = %{user: %{name: "New", email: email, password: valid_user_password()}}
    conn |> post("/register", if(invitation_id, do: params |> Map.put(:invitation, invitation_id), else: params))
  end

  # call the action directly, with what Ueberauth assigns once GitHub answered
  defp github(conn, email, opts \\ []) do
    user = %{"login" => "gh", "name" => "GitHub", "avatar_url" => "https://acme.test/a.png", "emails" => [%{"email" => email, "primary" => true, "verified" => opts[:verified] != false}]}

    conn
    |> bypass_through(AzimuttWeb.Router, [:browser])
    |> get("/auth/github/callback")
    |> Plug.Conn.assign(:ueberauth_auth, %Ueberauth.Auth{provider: :github, uid: opts[:uid] || 1, extra: %{raw_info: %{user: user}}})
    |> UserOauthController.callback(%{"provider" => "github"})
  end

  defp heroku(conn, email, resource \\ nil) do
    {resource, now} = {resource || heroku_resource_fixture(), System.os_time(:second)}
    conn |> post("/heroku/login", resource_id: resource.id, timestamp: "#{now}", resource_token: Crypto.sha1("#{resource.id}:#{@salt}:#{now}"), app: "app", email: email)
  end

  defp clever_cloud(conn, email, resource \\ nil) do
    {resource, now} = {resource || clever_cloud_resource_fixture(), System.os_time(:second)}
    conn |> post("/clevercloud/login", id: resource.id, timestamp: "#{now}", token: Crypto.sha1("#{resource.id}:#{@salt}:#{now}"), email: email)
  end
end
