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

  test "open makes accounts; invite only with a valid invite; closed never" do
    for invited <- [true, false] do
      assert SignupMode.may_create?(:open, invited)
      refute SignupMode.may_create?(:closed, invited)
    end

    assert SignupMode.may_create?(:invite, true)
    refute SignupMode.may_create?(:invite, false)
  end
end
