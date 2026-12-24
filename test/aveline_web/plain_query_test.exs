defmodule AvelineWeb.PlainQueryTest do
  @moduledoc """
  A page asked for with a query that is not UTF-8 is the page
  (`AvelineWeb.Plugs.PlainQuery`); a JSON door keeps its refusal.
  """
  use AvelineWeb.ChatCase, async: false

  alias AvelineWeb.Plugs.PlainQuery

  test "what reads and what does not" do
    assert PlainQuery.readable?("found=q%3Dcrop%26thread%3D7")
    assert PlainQuery.readable?("a=1&b")
    refute PlainQuery.readable?("found=%00%ff")
    refute PlainQuery.readable?("found=%ff")
  end

  test "a page with such a query is the page, as it is without one; a door still refuses" do
    owner = account("own")
    ws = workspace(owner, "plain")
    page = fn path -> Phoenix.ConnTest.dispatch(signed_in(owner), AvelineWeb.Endpoint, :get, path, nil) end

    plain = page.("/w/#{ws.slug}/skills/some-skill")
    assert plain.status == 200

    for query <- ["found=%00%ff", "found=%ff", "%ff=1"] do
      got = page.("/w/#{ws.slug}/skills/some-skill?" <> query)
      assert got.status == 200, query
      assert byte_size(got.resp_body) == byte_size(plain.resp_body) or got.resp_body =~ "<html", query
    end

    assert page.("/w/#{ws.slug}/t/1?found=%ff").status == 200

    # A door spelled with an escape is the same door: the same refusal.
    for door <- ["/%70api/me?x=%ff", "/p%61pi/me?x=%ff", "/%61pi/me?x=%ff"] do
      assert_raise Plug.Conn.InvalidQueryError, fn ->
        Phoenix.ConnTest.dispatch(signed_in(owner), AvelineWeb.Endpoint, :get, door, nil)
      end
    end

    assert_raise Plug.Conn.InvalidQueryError, fn ->
      Phoenix.ConnTest.dispatch(
        signed_in(owner),
        AvelineWeb.Endpoint,
        :get,
        "/papi/workspaces/#{ws.slug}/search?q=%ff",
        nil
      )
    end
  end
end
