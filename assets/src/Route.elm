module Route exposing (Route(..), fromUrl, title)

{-| Every address the app answers, as the server's router does: `/` home,
`/new` a new workspace, `/w/<slug>` a workspace (the server's door: a
non-member gets the unknown page), `/login/<token>` the page a mailed link
opens, anything else the unknown page.
-}

import Url exposing (Url)
import Url.Parser as Parser exposing ((</>), Parser)


type Route
    = Home
    | NewWorkspace
    | Workspace String
    | Login String
    | NotFound


parser : Parser (Route -> a) a
parser =
    Parser.oneOf
        [ Parser.map Home Parser.top
        , Parser.map NewWorkspace (Parser.s "new")
        , Parser.map Login (Parser.s "login" </> Parser.string)
        ]


{-| `/w/<slug>` and every address under it are the workspace's page (the
server serves them all behind the door; the chat's addresses arrive in PR 3).
-}
fromUrl : Url -> Route
fromUrl url =
    case String.split "/" url.path |> List.filter ((/=) "") of
        "w" :: slug :: _ ->
            Workspace (Url.percentDecode slug |> Maybe.withDefault slug)

        _ ->
            Parser.parse parser url |> Maybe.withDefault NotFound


{-| The document's title for a route, as the server's `<title>` says it. A
workspace's own name is the page's to say once it has it.
-}
title : Route -> String
title route =
    case route of
        Home ->
            "Aveline"

        NewWorkspace ->
            "New workspace · Aveline"

        Workspace _ ->
            "Aveline"

        Login _ ->
            "Log in · Aveline"

        NotFound ->
            "Not found · Aveline"
