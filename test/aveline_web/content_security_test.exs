defmodule AvelineWeb.ContentSecurityTest do
  @moduledoc """
  The shell's Content-Security-Policy (`AvelineWeb.Plugs.ContentSecurity`):
  on every page, this origin only, no framing; the shell itself carries no
  inline script or style the policy would refuse. The smokes check that
  the running client meets no violation (playwright/lib/browser.js).
  """
  use AvelineWeb.ConnCase, async: true

  test "every page of the shell carries the policy, and the shell has nothing inline", %{conn: conn} do
    for path <- ["/", "/login", "/w/no-such-workspace", "/no/such/page"] do
      page = get(conn, path)
      assert [policy] = get_resp_header(page, "content-security-policy"), path

      for directive <- [
            "default-src 'self'",
            "script-src 'self'",
            "style-src 'self'",
            "img-src 'self' data: blob:",
            "object-src 'none'",
            "base-uri 'self'",
            "form-action 'self'",
            "frame-ancestors 'none'"
          ] do
        assert policy =~ directive, "#{path}: #{directive}"
      end

      assert policy =~ ~r/connect-src 'self' ws:\/\/www\.example\.com(;|$)/
      refute policy =~ "unsafe"

      html = page.resp_body
      refute html =~ ~r/<script(?![^>]*\bsrc=)[^>]*>/, path
      refute html =~ ~r/<style\b|\sstyle="|\son[a-z]+="/, path
    end
  end
end
