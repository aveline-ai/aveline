port module Device exposing (forget, keep)

{-| What this browser keeps for the person signed in, outside the
session (docs/client.md, "The Search Desk": the recent searches; "The
phone's bar: the other workspaces": the workspaces opened here).
-}


{-| Logged out: what was kept on the device for the person is taken
away, so the next person to sign in on this browser does not see it.
-}
forget : Cmd msg
forget =
    deviceForget ()


port deviceForget : () -> Cmd msg


{-| The workspaces the person has opened on this device (`Recents`),
kept under their own key.
-}
keep : String -> String -> Cmd msg
keep key value =
    deviceKeep { key = key, value = value }


port deviceKeep : { key : String, value : String } -> Cmd msg
