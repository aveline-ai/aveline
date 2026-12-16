port module News.Live exposing (nudges)

{-| Where the server says to look again (`AvelineWeb.MeChannel`, over the
workspace's socket: assets/js/workspace/workspace.js): slugs, or none as the
page begins to listen, when anything may have been missed.
-}


port workspaceNews : (List String -> msg) -> Sub msg


nudges : (List String -> msg) -> Sub msg
nudges =
    workspaceNews
