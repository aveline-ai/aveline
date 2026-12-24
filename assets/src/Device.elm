port module Device exposing (forget)

{-| What this browser keeps for the person signed in, outside the
session (docs/client.md, "The Search Desk": the recent searches).
-}


{-| Logged out: what was kept on the device for the person is taken
away, so the next person to sign in on this browser does not see it.
-}
forget : Cmd msg
forget =
    deviceForget ()


port deviceForget : () -> Cmd msg
