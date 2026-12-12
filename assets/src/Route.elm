module Route exposing (Route(..), fromUrl, fromUrlWith, title, workspaceBase)

{-| Every address the app answers, as the server's router does: `/` home,
`/new` a new workspace, `/w/<slug>/...` a workspace's page (the server's
door: a non-member gets the unknown page), `/login/<token>` the page a
mailed link opens, `/invite/<token>` an invite link's page, anything else
the unknown page.

Under `/w/<slug>` the workspace's own addresses (`Workspace.Route`: the
Inbox, a thread, the releases, ...) are the page's; one the page does not
answer, or one of a section this build does not show
(`Workspace.Sections.shipped`), is the unknown page.

-}

import Url exposing (Url)
import Url.Parser as Parser exposing ((</>), Parser)
import Workspace.Route as WRoute
import Workspace.Sections as Sections exposing (Section)


type Route
    = Home
    | NewWorkspace
    | Workspace String WRoute.Route
    | Login String
    | Invite String
    | NotFound


parser : Parser (Route -> a) a
parser =
    Parser.oneOf
        [ Parser.map Home Parser.top
        , Parser.map NewWorkspace (Parser.s "new")
        , Parser.map Login (Parser.s "login" </> Parser.string)
        , Parser.map Invite (Parser.s "invite" </> Parser.string)
        ]


{-| A workspace's page address: `/w/<slug>`.
-}
workspaceBase : String -> String
workspaceBase slug =
    "/w/" ++ slug


fromUrl : Url -> Route
fromUrl =
    fromUrlWith Sections.shipped


{-| The route with these sections shown (the tests try every one).
-}
fromUrlWith : List Section -> Url -> Route
fromUrlWith sections url =
    case String.split "/" url.path |> List.filter ((/=) "") of
        "w" :: rawSlug :: _ ->
            case WRoute.fromUrl (workspaceBase rawSlug) url of
                Just at ->
                    if Sections.allows sections at then
                        Workspace (Url.percentDecode rawSlug |> Maybe.withDefault rawSlug) at

                    else
                        NotFound

                Nothing ->
                    NotFound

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

        Workspace _ _ ->
            "Aveline"

        Login _ ->
            "Log in · Aveline"

        Invite _ ->
            "Join · Aveline"

        NotFound ->
            "Not found · Aveline"
