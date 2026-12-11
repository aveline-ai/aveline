defmodule AvelineWeb.Workshop.StoreTest do
  @moduledoc """
  The rows (`Workshop.Store`): an approval answered once (a second write
  finds no pending card), with the answerer's role as it was; a reader's
  mark that never moves back; a message read back with its author from the
  row; any number of owners, and the role's check.

  Ported from the Workshop's `Workshop.StoreTest` onto `Aveline.Chat.Store`
  in one workspace (`AvelineWeb.WorkshopCase.Store`): roles are the
  workspace's memberships (`set_role/2` here writes one).
  """
  use AvelineWeb.WorkshopCase, async: false

  alias AvelineWeb.WorkshopCase.Store

  test "a card is answered once, with the role the answerer held" do
    owner = account("owner")
    thread = Store.create_thread("Cards", owner.id).id
    c = card(thread, "deploy-1")
    assert c.card.state == "pending"
    assert Store.answer(c.id, "approved", owner.id)
    refute Store.answer(c.id, "declined", owner.id)
    again = Store.message(c.id)
    assert again.card.state == "approved"
    assert again.card.answered_role == "owner"
    assert again.card.answered_by_name == owner.name
    assert is_integer(again.card.answered_ms)
    # The role stays as it was when it answered, whatever happens to it after.
    :ok = Store.set_role(owner.id, nil)
    assert Store.message(c.id).card.answered_role == "owner"
  end

  test "a reader's mark only moves forward, and unread counts others' words" do
    me = account("member")
    thread = Store.create_thread("Marks", me.id).id
    a = text(thread, nil)
    b = text(thread, nil)
    _mine = text(thread, me.id)
    :ok = Store.mark_read(me.id, thread, b.id)
    :ok = Store.mark_read(me.id, thread, a.id)
    listed = fn -> Enum.filter(Store.threads(me.id, nil, 200), &(&1.thread.id == thread)) end
    assert [%{unread: 0}] = listed.()
    text(thread, nil)
    assert [%{unread: 1}] = listed.()
  end

  test "a message keeps the role its author wrote in" do
    me = account("member")
    thread = Store.create_thread("Roles", me.id).id
    m = text(thread, me.id)
    assert m.author == %{user_id: me.id, name: me.name, role: "member"}
    :ok = Store.set_role(me.id, "owner")
    assert Store.message(m.id).author.role == "member"
  end

  test "any number of owners, by the database too; the role is still owner, member or null" do
    a = account("owner")
    b = account(nil)
    :ok = Store.set_role(b.id, "owner")
    assert Store.role(a.id) == "owner"
    assert Store.role(b.id) == "owner"
    assert Store.owners_other_than(a.id) == 1
    assert Store.owners_other_than(b.id) == 1

    assert_raise Postgrex.Error, fn ->
      Repo.query!(
        "UPDATE memberships SET role = 'admin' WHERE user_id = $1::text::uuid AND workspace_id = $2::text::uuid",
        [b.id, workspace_id()]
      )
    end
  end

  test "two owners: either answers, once; the second write finds no pending card" do
    a = account("owner")
    b = account("owner")
    thread = Store.create_thread("Two owners", a.id).id
    c = card(thread, "deploy-two")
    assert Store.answer(c.id, "approved", b.id)
    refute Store.answer(c.id, "declined", a.id)
    again = Store.message(c.id)
    assert again.card.state == "approved"
    assert again.card.answered_by_id == b.id
    assert again.card.answered_role == "owner"
  end

  test "an answer lands only while the answerer holds the owner role" do
    owner = account("owner")
    member = account("member")
    thread = Store.create_thread("Roles", owner.id).id
    c = card(thread, "deploy-role")
    refute Store.answer(c.id, "approved", member.id)
    :ok = Store.set_role(owner.id, "member")
    refute Store.answer(c.id, "approved", owner.id)
    assert Store.message(c.id).card.state == "pending"
  end
end
