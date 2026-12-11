defmodule Aveline.SignIn.CodeStrikes do
  @moduledoc """
  The store of wrong codes per address (`code_strikes`), in the database so
  a restart forgets nothing. One row an address: the start of its hour and
  its count. Recording a strike is one upsert: within the hour it adds one,
  past it the hour starts again at one. What the count means is
  `Aveline.SignIn.Rules.strike_verdict/1`.
  """
  alias Aveline.Repo
  alias Aveline.SignIn.Rules

  @doc "Count one wrong code for this address at `now`; its count in the hour."
  @spec record(String.t(), DateTime.t()) :: pos_integer()
  def record(email, now) do
    {_limit, window_s} = Rules.strikes()
    since = DateTime.add(now, -window_s, :second)

    %{rows: [[count]]} =
      Repo.query!(
        """
        INSERT INTO code_strikes AS s (email, window_start, count) VALUES ($1, $2, 1)
        ON CONFLICT (email) DO UPDATE SET
          count = CASE WHEN s.window_start > $3 THEN s.count + 1 ELSE 1 END,
          window_start = CASE WHEN s.window_start > $3 THEN s.window_start ELSE $2 END
        RETURNING count
        """,
        [email, now, since]
      )

    count
  end
end
