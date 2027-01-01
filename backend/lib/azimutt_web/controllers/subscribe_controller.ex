defmodule AzimuttWeb.SubscribeController do
  use AzimuttWeb, :controller
  alias Azimutt.Accounts
  alias Azimutt.Organizations
  alias Azimutt.Utils.Result
  action_fallback AzimuttWeb.FallbackController

  def index(conn, params) do
    source = params["source"] || "user-subscribe"
    current_user = conn.assigns.current_user
    organization = Accounts.get_user_default_organization(current_user)
    conn |> redirect(to: Routes.organization_billing_path(conn, :index, organization, source: source))
  end

  def price(conn, %{"plan" => plan_id, "freq" => freq}) do
    current_user = conn.assigns.current_user
    organizations = Organizations.list_organizations(current_user) |> Enum.sort(fn a, b -> org_order(a) < org_order(b) end)

    with {:ok, plan} <- Azimutt.plans() |> find_by_name(plan_id),
         {:ok, price} <- plan |> Map.take([:monthly, :yearly]) |> find_by_name(freq) do
      conn
      |> put_root_layout({AzimuttWeb.LayoutView, "root_organization_new.html"})
      |> render("index.html", plan: plan, freq: freq, price: price, organizations: organizations)
    end
  end

  # don't transform user input to atoms: they are never garbage collected
  defp find_by_name(values, name), do: values |> Enum.find_value(fn {k, v} -> if(to_string(k) == name, do: v) end) |> Result.from_nillable()

  defp org_order(o) do
    priority =
      case o.plan do
        "free" -> 1
        "pro" -> 2
        "solo" -> 3
        "team" -> 4
        "enterprise" -> 5
        _ -> 0
      end

    "#{priority}-#{o.name}"
  end
end
