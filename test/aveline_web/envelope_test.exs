defmodule AvelineWeb.EnvelopeTest do
  use ExUnit.Case, async: true

  alias AvelineWeb.Envelope

  @reasons [
    :not_an_address,
    :dead,
    :wrong_code,
    :signup_closed,
    :signed_out,
    :username_taken,
    :blank,
    :too_long,
    :too_short,
    :unprintable,
    :has_at,
    :site_voice,
    :name_blank,
    :name_too_long,
    :name_unprintable,
    :slug_invalid,
    :slug_taken,
    :workspace_cap,
    :workspace_rate,
    :default_rate,
    :news_rate,
    :csrf,
    :not_found
  ]

  test "a success is ok and its payload" do
    {200, body} = Envelope.ok(%{user: nil})
    assert Jason.decode!(IO.iodata_to_binary(body)) == %{"ok" => true, "user" => nil}
  end

  test "every reason a door returns is a status, a code and a sentence" do
    for reason <- @reasons do
      {status, body} = Envelope.error(reason)
      assert status in [401, 403, 404, 409, 422, 429]

      assert %{"ok" => false, "error" => %{"code" => code, "message" => message}} =
               Jason.decode!(IO.iodata_to_binary(body))

      assert code != "" and message != ""
    end
  end

  test "a reason nobody explained crashes rather than say something vague" do
    assert_raise FunctionClauseError, fn -> Envelope.error(:never_heard_of_it) end
  end

  test "every dead sign-in says one sentence" do
    assert {422, "validation_failed", "That sign-in link has expired. Ask for a new one."} = Envelope.explain(:dead)
  end
end
