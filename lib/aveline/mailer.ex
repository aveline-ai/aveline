defmodule Aveline.Mailer do
  @moduledoc """
  The one mailer: Postmark (over Req) in production when POSTMARK_TOKEN is
  set, `Aveline.Mail.Off` when it is not, a local mailbox in development
  (`/dev/mailbox`), Swoosh's test adapter under `mix test`.
  """
  use Swoosh.Mailer, otp_app: :aveline
end
