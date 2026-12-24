module Workspace.Route exposing (DocsAt(..), Route(..), docSlug, found, fromPath, fromUrl, skillName, toPath, withFound)

{-| Where in the Workspace: the Inbox (`<base>`), one thread
(`<base>/t/:id`), the releases (`<base>/releases`), the reader's own
agent's panel (`<base>/agent`), the docs (`<base>/docs`; `DocsAt` names
where in them), the members (`<base>/team`) or the skills
(`<base>/skills`, one at `<base>/skills/<name>`) or the Search Desk
(`<base>/search`, its state in the query). The base is the workspace's (`Config.pageBase`,
`/w/<slug>`). Any other address under the base is no address of the
page (`Nothing`): the host's unknown page. Which sections are drawn at all
is `Workspace.Sections`' to say.
-}

import Url exposing (Url)


type Route
    = Inbox
    | Thread Int
    | Releases
    | Release String
    | MyAgent
    | Settings
    | Team
    | TeamMember String
    | Skills
    | Skill String
    | Docs DocsAt
      -- The Search Desk: its query, as the address has it ("": none;
      -- `Workspace.Search.Address` reads it)
    | Search String


{-| Where in the docs: the list (`/docs`), the tags (`/docs/tags`), a new
doc's editor (`/docs/new`), a doc (`/docs/<slug>`), one of its versions
(`/docs/<slug>/v/<n>`), its history (`/docs/<slug>/history`) or its editor
(`/docs/<slug>/edit`). A slug is lowercase letters, digits and hyphens,
60 at most; `tags` and `new` are never a doc's.
-}
type DocsAt
    = DocList
    | DocTags
    | DocNew
    | DocPage String
    | DocVersion String Int
    | DocHistory String
    | DocEdit String
    | QueryList
    | QueryNew
    | QueryPage String
    | QueryEdit String
    | QueryHistory String
    | DocView String (Maybe Bool)
    | ViewNew
    | ViewEdit String


{-| The doc an address is about, if any.
-}
docSlug : DocsAt -> Maybe String
docSlug at =
    case at of
        DocPage s ->
            Just s

        DocVersion s _ ->
            Just s

        DocHistory s ->
            Just s

        DocEdit s ->
            Just s

        _ ->
            Nothing


{-| The Workspace address a URL names, if any. The query is read for the
releases, a saved view and the Search Desk; the fragment never.
-}
fromUrl : String -> Url -> Maybe Route
fromUrl base url =
    case fromPath base url.path of
        Just (Search _) ->
            Just (Search (Maybe.withDefault "" url.query))

        Just Releases ->
            -- One release picked: `<base>/releases?v=<version>` (the same
            -- page address, so a host serves nothing new).
            case url.query |> Maybe.andThen versionOf of
                Just v ->
                    Just (Release v)

                Nothing ->
                    Just Releases

        Just (Docs DocList) ->
            -- A saved view: `<base>/docs?view=<slug>`, its board or list
            -- picked by `&layout=` (else the view's own).
            case url.query |> Maybe.andThen (param "view") |> Maybe.andThen viewSlug of
                Just slug ->
                    Just
                        (Docs
                            (DocView slug
                                (case url.query |> Maybe.andThen (param "layout") of
                                    Just "board" ->
                                        Just True

                                    Just "list" ->
                                        Just False

                                    _ ->
                                        Nothing
                                )
                            )
                        )

                Nothing ->
                    Just (Docs DocList)

        other ->
            other


{-| The search a thread or a doc was opened from, when its address
carries one (`?found=<the Search Desk's query, percent-encoded>`): the
strip above it is the address's, so a reload keeps it (docs/client.md,
"The Search Desk").
-}
found : Url -> Maybe String
found url =
    url.query
        |> Maybe.andThen (param "found")
        |> Maybe.andThen Url.percentDecode
        |> Maybe.andThen
            (\q ->
                if q == "" then
                    Nothing

                else
                    Just q
            )


{-| A page's address with the search it was opened from.
-}
withFound : String -> String -> String
withFound query path =
    if query == "" then
        path

    else
        path
            ++ (if String.contains "?" path then
                    "&"

                else
                    "?"
               )
            ++ "found="
            ++ Url.percentEncode query


param : String -> String -> Maybe String
param name query =
    query
        |> String.split "&"
        |> List.filterMap
            (\pair ->
                case String.split "=" pair of
                    [ k, v ] ->
                        if k == name then
                            Just v

                        else
                            Nothing

                    _ ->
                        Nothing
            )
        |> List.head


viewSlug : String -> Maybe String
viewSlug slug =
    if String.length slug >= 1 && String.length slug <= 40 && String.all (\c -> Char.isLower c || Char.isDigit c || c == '-') slug && not (String.startsWith "-" slug) then
        Just slug

    else
        Nothing


versionOf : String -> Maybe String
versionOf query =
    query
        |> String.split "&"
        |> List.filterMap
            (\pair ->
                case String.split "=" pair of
                    [ "v", v ] ->
                        if String.startsWith "v" v && String.length v <= 12 && String.length v > 1 && String.all Char.isDigit (String.dropLeft 1 v) then
                            Just v

                        else
                            Nothing

                    _ ->
                        Nothing
            )
        |> List.head


fromPath : String -> String -> Maybe Route
fromPath base path =
    let
        root =
            trimSlashes base

        segments s =
            String.split "/" (trimSlashes s) |> List.filter ((/=) "")

        under =
            segments path
    in
    case dropPrefix (segments root) under of
        Just [] ->
            Just Inbox

        Just [ "releases" ] ->
            Just Releases

        Just [ "agent" ] ->
            Just MyAgent

        Just [ "settings" ] ->
            Just Settings

        Just [ "team" ] ->
            Just Team

        Just [ "search" ] ->
            Just (Search "")

        Just [ "team", member ] ->
            if String.length member <= 64 && String.all (\c -> Char.isAlphaNum c || c == '-') member then
                Just (TeamMember member)

            else
                Nothing

        Just [ "skills" ] ->
            Just Skills

        Just [ "skills", name ] ->
            skillName name |> Maybe.map Skill

        Just ("docs" :: rest) ->
            docsAt rest |> Maybe.map Docs

        Just [ "t", id ] ->
            String.toInt id |> Maybe.map Thread

        _ ->
            Nothing


{-| A skill's name, as the server takes one (docs/api.md, "Skills"): its
folder's name, lowercase letters, digits and hyphens, a letter or a digit
first, 64 at most. Anything else names no skill: no address.
-}
skillName : String -> Maybe String
skillName name =
    if
        String.length name
            >= 1
            && String.length name
            <= 64
            && not (String.startsWith "-" name)
            && String.all (\c -> (Char.isLower c && Char.isAlpha c) || Char.isDigit c || c == '-') name
    then
        Just name

    else
        Nothing


docsAt : List String -> Maybe DocsAt
docsAt rest =
    case rest of
        [] ->
            Just DocList

        [ "tags" ] ->
            Just DocTags

        [ "new" ] ->
            Just DocNew

        [ "queries" ] ->
            Just QueryList

        [ "views", "new" ] ->
            Just ViewNew

        [ "views", slug, "edit" ] ->
            viewSlug slug |> Maybe.map ViewEdit

        [ "queries", "new" ] ->
            Just QueryNew

        [ "queries", name ] ->
            ifQuery name QueryPage

        [ "queries", name, "edit" ] ->
            ifQuery name QueryEdit

        [ "queries", name, "history" ] ->
            ifQuery name QueryHistory

        [ slug ] ->
            ifSlug slug DocPage

        [ slug, "history" ] ->
            ifSlug slug DocHistory

        [ slug, "edit" ] ->
            ifSlug slug DocEdit

        [ slug, "v", n ] ->
            String.toInt n
                |> Maybe.andThen positive
                |> Maybe.andThen (\v -> ifSlug slug (\s -> DocVersion s v))

        _ ->
            Nothing


{-| A saved query's name: a lowercase letter, then lowercase letters,
digits and hyphens, 40 at most (`new` is never one).
-}
ifQuery : String -> (String -> DocsAt) -> Maybe DocsAt
ifQuery name make =
    case String.uncons name of
        Just ( first, _ ) ->
            if
                String.length name
                    <= 40
                    && Char.isLower first
                    && String.all (\c -> Char.isLower c || Char.isDigit c || c == '-') name
                    && name
                    /= "new"
            then
                Just (make name)

            else
                Nothing

        Nothing ->
            Nothing


ifSlug : String -> (String -> DocsAt) -> Maybe DocsAt
ifSlug slug make =
    case String.uncons slug of
        Just ( first, _ ) ->
            if
                String.length slug
                    <= 60
                    && first
                    /= '-'
                    && String.all (\c -> (Char.isLower c && Char.isAlpha c) || Char.isDigit c || c == '-') slug
                    && not (List.member slug [ "tags", "new", "queries", "views" ])
            then
                Just (make slug)

            else
                Nothing

        Nothing ->
            Nothing


dropPrefix : List String -> List String -> Maybe (List String)
dropPrefix prefix list =
    case ( prefix, list ) of
        ( [], rest ) ->
            Just rest

        ( p :: ps, x :: xs ) ->
            if p == x then
                dropPrefix ps xs

            else
                Nothing

        ( _ :: _, [] ) ->
            Nothing


trimSlashes : String -> String
trimSlashes s =
    if String.endsWith "/" s && String.length s > 1 then
        trimSlashes (String.dropRight 1 s)

    else
        s


{-| The address of a Workspace place under the base.
-}
toPath : String -> Route -> String
toPath base route =
    let
        root =
            if base == "/" then
                ""

            else
                trimSlashes base
    in
    case route of
        Inbox ->
            if root == "" then
                "/"

            else
                root

        Thread id ->
            root ++ "/t/" ++ String.fromInt id

        Releases ->
            root ++ "/releases"

        Release v ->
            root ++ "/releases?v=" ++ v

        MyAgent ->
            root ++ "/agent"

        Settings ->
            root ++ "/settings"

        Team ->
            root ++ "/team"

        TeamMember member ->
            root ++ "/team/" ++ member

        Skills ->
            root ++ "/skills"

        Skill name ->
            root ++ "/skills/" ++ name

        Search query ->
            root
                ++ "/search"
                ++ (if query == "" then
                        ""

                    else
                        "?" ++ query
                   )

        Docs at ->
            root
                ++ "/docs"
                ++ (case at of
                        DocList ->
                            ""

                        DocTags ->
                            "/tags"

                        DocNew ->
                            "/new"

                        DocPage s ->
                            "/" ++ s

                        DocVersion s n ->
                            "/" ++ s ++ "/v/" ++ String.fromInt n

                        DocHistory s ->
                            "/" ++ s ++ "/history"

                        DocEdit s ->
                            "/" ++ s ++ "/edit"

                        QueryList ->
                            "/queries"

                        QueryNew ->
                            "/queries/new"

                        QueryPage n ->
                            "/queries/" ++ n

                        QueryEdit n ->
                            "/queries/" ++ n ++ "/edit"

                        QueryHistory n ->
                            "/queries/" ++ n ++ "/history"

                        DocView slug layout ->
                            "?view="
                                ++ slug
                                ++ (case layout of
                                        Just True ->
                                            "&layout=board"

                                        Just False ->
                                            "&layout=list"

                                        Nothing ->
                                            ""
                                   )

                        ViewNew ->
                            "/views/new"

                        ViewEdit slug ->
                            "/views/" ++ slug ++ "/edit"
                   )


positive : Int -> Maybe Int
positive n =
    if n > 0 then
        Just n

    else
        Nothing
