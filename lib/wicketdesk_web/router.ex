defmodule WicketdeskWeb.Router do
  use WicketdeskWeb, :router

  import WicketdeskWeb.Auth

  # Only our own scripts, styles and fonts may load, and no other website may
  # show these pages in a frame.
  @content_security_policy Enum.join(
                             [
                               "default-src 'self'",
                               "img-src 'self' data:",
                               "style-src 'self' 'unsafe-inline'",
                               "object-src 'none'",
                               "base-uri 'self'",
                               "form-action 'self'",
                               "frame-ancestors 'none'"
                             ],
                             "; "
                           )

  # The chat box, which approved websites show in a frame. It uses no cookies.
  pipeline :framed do
    plug :accepts, ["html"]
    plug :put_secure_browser_headers, %{"content-security-policy" => @content_security_policy}
  end

  pipeline :browser do
    plug :accepts, ["html"]
    plug :fetch_session
    plug :fetch_live_flash
    plug :put_root_layout, html: {WicketdeskWeb.Layouts, :root}
    plug :refuse_forged_forms
    plug :put_secure_browser_headers, %{"content-security-policy" => @content_security_policy}
    plug :fetch_current_scope
  end

  scope "/", WicketdeskWeb do
    get "/health", PageController, :health
  end

  scope "/", WicketdeskWeb do
    pipe_through :framed

    get "/embed/:key", ChatController, :embed
  end

  scope "/", WicketdeskWeb do
    pipe_through [:browser, :redirect_if_signed_in]

    get "/", PageController, :home
    get "/register", RegistrationController, :new
    post "/register", RegistrationController, :create
    get "/sign-in", SessionController, :new
    post "/sign-in", SessionController, :create
    get "/forgot-password", PasswordResetController, :new
    post "/forgot-password", PasswordResetController, :create
  end

  scope "/", WicketdeskWeb do
    pipe_through :browser

    delete "/sign-out", SessionController, :delete
    get "/chat/:key", ChatController, :show
    get "/join", InvitationController, :show
    post "/join", InvitationController, :accept
    get "/new-password", PasswordResetController, :edit
    post "/new-password", PasswordResetController, :update
    get "/privacy", PageController, :privacy
  end

  scope "/", WicketdeskWeb do
    pipe_through [:browser, :require_signed_in, :require_reports]

    get "/reports/chats.csv", ReportController, :chats
  end

  scope "/company/data", WicketdeskWeb do
    pipe_through [:browser, :require_signed_in, :require_owner]

    get "/", CompanyDataController, :show
    post "/download", CompanyDataController, :download
    post "/delete", CompanyDataController, :delete
  end

  scope "/", WicketdeskWeb do
    pipe_through [:browser, :require_signed_in]

    get "/account", AccountController, :edit
    put "/account", AccountController, :update

    live_session :staff, on_mount: {WicketdeskWeb.Auth, :signed_in} do
      live "/inbox", InboxLive
      live "/inbox/:id", InboxLive
      live "/search", SearchLive
      live "/team", TeamLive
    end

    live_session :managers,
      on_mount: [{WicketdeskWeb.Auth, :signed_in}, {WicketdeskWeb.Auth, :sees_reports}] do
      live "/reports", ReportsLive
      live "/reports/now", TeamNowLive
      live "/reports/activity", ActivityLive
    end

    live_session :company_editors,
      on_mount: [{WicketdeskWeb.Auth, :signed_in}, {WicketdeskWeb.Auth, :edits_company}] do
      live "/company", CompanyLive
      live "/company/replies", SavedRepliesLive
    end
  end
end
