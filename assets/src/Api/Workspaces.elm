module Api.Workspaces exposing (create)

{-| Workspaces: making one (`POST /papi/workspaces`; its maker is its
owner). A workspace's own doors are its page's (`Workspace.Page`).
-}

import Api exposing (Error)
import Json.Decode as D
import Json.Encode as E
import Session exposing (Place, Session)


create : Session -> { name : String, slug : String } -> (Result Error Place -> msg) -> Cmd msg
create session { name, slug } toMsg =
    Api.post session
        "/papi/workspaces"
        (E.object [ ( "name", E.string name ), ( "slug", E.string slug ) ])
        (D.field "workspace" Session.placeDecoder)
        toMsg
