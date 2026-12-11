defmodule Aveline.RecordingMailer do
  @moduledoc """
  A mail adapter for tests that says which process delivered: it sends
  `{:mail_sent_from, pid}` to the test (its `$callers`), so a test can
  prove the request did no mail work itself.
  """
  use Swoosh.Adapter

  @impl true
  def deliver(_email, _config) do
    for pid <- List.wrap(Process.get(:"$callers")), do: send(pid, {:mail_sent_from, self()})
    {:ok, %{}}
  end
end
