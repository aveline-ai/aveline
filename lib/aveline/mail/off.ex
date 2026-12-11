defmodule Aveline.Mail.Off do
  @moduledoc """
  The mailer of an instance with no mail configured: it sends nothing and
  says so. People on such an instance sign in by a link its operator
  prints (`Aveline.Release.sign_in_link/2`, docs/identity.md, "No mail").
  """
  use Swoosh.Adapter

  @impl true
  def deliver(_email, _config), do: {:error, :mail_off}
end
