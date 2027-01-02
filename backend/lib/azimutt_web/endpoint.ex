defmodule AzimuttWeb.Endpoint do
  if System.get_env("SENTRY") == "true", do: use(Sentry.PlugCapture)
  use Phoenix.Endpoint, otp_app: :azimutt

  # The session will be stored in the cookie and signed,
  # this means its contents can be read but not tampered with.
  # Set :encryption_salt if you would also like to encrypt it.
  # see https://hexdocs.pm/plug/Plug.Session.html#module-options
  @session_options [
    store: :cookie,
    key: "_azimutt_key",
    signing_salt: "9EWvUx5K",
    domain: Azimutt.config(:host),
    same_site: "None",
    secure: true
  ]

  # only used by the LiveDashboard, see the router: don't expose it in production
  if Azimutt.Application.env() in [:dev, :test, :staging] do
    socket "/live", Phoenix.LiveView.Socket, websocket: [connect_info: [session: @session_options]]
  end

  # Serve at "/" the static files from "priv/static" directory.
  #
  # You should set gzip to true if you are running phx.digest
  # when deploying your static files in production.
  plug Plug.Static,
    at: "/",
    from: :azimutt,
    gzip: false,
    only:
      ~w(assets blog gallery elm fonts images android-chrome-192x192.png android-chrome-512x512.png apple-touch-icon.png browserconfig.xml favicon.ico favicon-16x16.png favicon-32x32.png mstile-150x150.png robots.txt safari-pinned-tab.svg screenshot.png screenshot-complex.png service-worker.js site.webmanifest)

  # Code reloading can be explicitly enabled under the
  # :code_reloader configuration of your endpoint.
  if code_reloading? do
    socket "/phoenix/live_reload/socket", Phoenix.LiveReloader.Socket
    plug Phoenix.LiveReloader
    plug Phoenix.CodeReloader
    plug Phoenix.Ecto.CheckRepoStatus, otp_app: :azimutt
  end

  plug Phoenix.LiveDashboard.RequestLogger,
    param_key: "request_logger",
    cookie_key: "request_logger"

  plug Plug.RequestId
  plug Plug.Telemetry, event_prefix: [:phoenix, :endpoint]

  # Since Plug.Parsers removes the raw request_body in body_parsers
  # we need to parse out the Stripe webhooks before this
  plug Stripe.WebhookPlug,
    at: "/webhook/stripe",
    handler: Azimutt.StripeHandler,
    secret: {Application, :get_env, [:stripity_stripe, :signing_secret]}

  plug Plug.Parsers,
    # 100 MB body size for multipart (approximately)
    parsers: [:urlencoded, :json, {:multipart, length: 100_000_000}],
    pass: ["*/*"],
    json_decoder: Phoenix.json_library()

  if System.get_env("SENTRY") == "true", do: plug(Sentry.PlugContext)
  plug Plug.MethodOverride
  plug Plug.Head
  plug :session
  plug AzimuttWeb.Router

  # options depend on PHX_SCHEME, known only at runtime in the Docker image (`plug Plug.Session, opts` reads them at compile time)
  defp session(conn, _opts), do: Plug.Session.call(conn, Plug.Session.init(session_options(Azimutt.config(:scheme))))

  # browsers ignore `secure` cookies over http, and `SameSite=None` ones if they are not `secure`
  defp session_options("http"), do: Keyword.merge(@session_options, same_site: "Lax", secure: false)
  defp session_options(_), do: @session_options
end
