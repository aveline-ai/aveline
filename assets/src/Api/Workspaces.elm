module Api.Workspaces exposing (create, news, setDefault)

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


{-| What each of the reader's workspaces' bells says now (`GET
/papi/me/news`), by slug: every one they are in, Nothing
for one that could not be counted.
-}
news : Session -> (Result Error (List ( String, Maybe Int )) -> msg) -> Cmd msg
news session toMsg =
    Api.get session
        "/papi/me/news"
        (D.field "workspaces" (D.list (D.map2 Tuple.pair (D.field "slug" D.string) (D.field "unread" (D.nullable D.int)))))
        toMsg


{-| The reader's default workspace, the one a fresh load of `/` opens
(`POST /papi/me/default-workspace`; Nothing clears it): their workspaces
as they hold them after it.
-}
setDefault : Session -> Maybe String -> (Result Error (List Place) -> msg) -> Cmd msg
setDefault session slug toMsg =
    Api.post session
        "/papi/me/default-workspace"
        (E.object [ ( "slug", Maybe.map E.string slug |> Maybe.withDefault E.null ) ])
        (D.field "workspaces" (D.list Session.placeDecoder))
        toMsg
