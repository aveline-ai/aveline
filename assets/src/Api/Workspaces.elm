module Api.Workspaces exposing (create, fetch)

{-| Workspaces: making one (`POST /papi/workspaces`; its maker is its
owner), and reading one behind its door (`GET /papi/workspaces/<slug>`,
the unknown answer for anyone who is not a member).
-}

import Api exposing (Error)
import Json.Decode as D
import Json.Encode as E
import Session exposing (Place, Session)
import Url


create : Session -> { name : String, slug : String } -> (Result Error Place -> msg) -> Cmd msg
create session { name, slug } toMsg =
    Api.post session
        "/papi/workspaces"
        (E.object [ ( "name", E.string name ), ( "slug", E.string slug ) ])
        (D.field "workspace" Session.placeDecoder)
        toMsg


fetch : Session -> String -> (Result Error Place -> msg) -> Cmd msg
fetch session slug toMsg =
    Api.get session ("/papi/workspaces/" ++ Url.percentEncode slug) (D.field "workspace" Session.placeDecoder) toMsg
