defmodule Aveline.SignIn.SignupModeTest do
  use ExUnit.Case, async: true

  alias Aveline.SignIn.SignupMode

  test "SIGNUP is open, invite or closed, and nothing else" do
    assert SignupMode.parse("open") == {:ok, :open}
    assert SignupMode.parse("invite") == {:ok, :invite}
    assert SignupMode.parse("closed") == {:ok, :closed}

    for bad <- ["Open", "", "yes", "invite-only"] do
      assert SignupMode.parse(bad) == {:error, :unknown_mode}
    end
  end

  test "only open makes accounts until invites exist" do
    assert SignupMode.may_create?(:open)
    refute SignupMode.may_create?(:invite)
    refute SignupMode.may_create?(:closed)
  end
end
