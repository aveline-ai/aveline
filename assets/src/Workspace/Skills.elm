module Workspace.Skills exposing
    ( Context
    , File
    , Listed
    , Listing
    , Load(..)
    , Model
    , Msg(..)
    , Open(..)
    , Request
    , Skill
    , Sync
    , body
    , contentView
    , detailOpen
    , footLine
    , freshFor
    , heard
    , init
    , listingDecoder
    , lost
    , missing
    , nameParts
    , pendingWords
    , railView
    , requestDecoder
    , show
    , size
    , skillDecoder
    , syncedLine
    , update
    )

{-| Skills (`<base>/skills`, `<base>/skills/<name>`), a section on the
shared frame (`Ui.TwoPane`), read only (docs/api.md, "Skills").

A workspace's skills are what its project's repository holds under
`.claude/skills/<name>/SKILL.md`. The instance fetches nothing: the
workspace's deployer sends what its checkout holds, each sync stamped
with its commit. The rail lists them by name (the name, what the
frontmatter says it is for), its head holds the one action, **Sync**, and
its foot the last sync. The content is the skill picked: its name, the
sync that last wrote it, its `SKILL.md` as Markdown, and the folder's
other files as a list of paths and sizes.

  - **Sync asks; it does not fetch.** A quiet button (the sheet's
    secondary one: reading is what the section is for). Pressing it posts a request the
    deployer hears (`POST skills/sync-request`). While one is pending
    the head says who asked and when in the button's place; once it is
    ten minutes old (the server then takes a new ask) the button is back
    beside it. The lobby's `skills` activity (`synced`, `requested`)
    reads the list again, and the open skill on `synced`.
  - **A skill's words are data.** `SKILL.md` is drawn by
    `Workspace.Markdown.view`, the docs' renderer: every piece is
    `Html.text`, a link its words and its address, never an anchor, raw
    HTML its characters. Nothing here runs or follows what a skill says.
  - A skill that is not there (a name that names none, or one a sync
    removed while it was open) is said in the content; the rail stays.

-}

import Html exposing (Html)
import Html.Attributes as A exposing (class, classList, id)
import Html.Events as E
import Json.Decode as D exposing (Decoder)
import Json.Encode as Enc
import Ui.TwoPane as TwoPane
import Workspace.Actor as Actor
import Workspace.Config exposing (Config)
import Workspace.Http as Api
import Workspace.Icon as Icon
import Workspace.Markdown as Markdown
import Workspace.Route as Route
import Workspace.Time as WTime


{-| A request for a sync: who asked (`Nothing` once the account is gone),
their role at that moment, when.
-}
type alias Request =
    { by : Maybe String
    , role : String
    , at : Int
    }


{-| A sync: the commit the deployer's checkout was at, when, what it
changed, the agent that sent it (always an agent: `by`), who minted its
key, and the request it answered.
-}
type alias Sync =
    { id : Int
    , commit : String
    , at : Int
    , added : Int
    , changed : Int
    , removed : Int
    , unchanged : Int
    , by : Actor.Writer
    , mintedBy : Maybe String
    , requested : Maybe Request
    }


{-| A skill in the list: no text. `syncedCommit` and `syncedAt` are the
sync that added or last changed it.
-}
type alias Listed =
    { name : String
    , description : Maybe String
    , bytes : Int
    , fileCount : Int
    , syncedCommit : String
    , syncedAt : Int
    }


type alias Listing =
    { skills : List Listed
    , lastSync : Maybe Sync
    , pending : Maybe Request
    }


type alias File =
    { path : String
    , size : Int
    }


{-| One skill, whole: `text` is `SKILL.md` exactly as it was sent,
`bodyLine` the line (from 1) its Markdown starts on, after the
frontmatter; `description` what the frontmatter says it is for.
-}
type alias Skill =
    { name : String
    , sha256 : String
    , bytes : Int
    , text : String
    , bodyLine : Int
    , description : Maybe String
    , files : List File
    , sync : Maybe Sync
    }


type Load a
    = Loading
    | Loaded a
    | Failed String


{-| The skill picked: none, on its way, read, not there, or refused in
the server's words.
-}
type Open
    = NonePicked
    | Waiting
    | Got Skill
    | Missing
    | Refused String


type alias Model =
    { config : Config
    , list : Load Listing
    , picked : Maybe String
    , skill : Open

    -- the ask is on its way; what the server said when it refused one
    , asking : Bool
    , refusal : Maybe String
    }


type Msg
    = GotList (Result Api.Error Listing)
    | GotSkill String (Result Api.Error Skill)
    | PressedSync
    | Asked (Result Api.Error Request)


init : Config -> Maybe String -> ( Model, Cmd Msg )
init config picked =
    ( { config = config
      , list = Loading
      , picked = picked
      , skill = opening picked
      , asking = False
      , refusal = Nothing
      }
    , Cmd.batch [ fetchList config, fetchSkill config picked ]
    )


opening : Maybe String -> Open
opening picked =
    case picked of
        Just _ ->
            Waiting

        Nothing ->
            NonePicked


fetchList : Config -> Cmd Msg
fetchList config =
    Api.get config (config.apiBase ++ "/skills") listingDecoder GotList


fetchSkill : Config -> Maybe String -> Cmd Msg
fetchSkill config picked =
    case picked of
        Just name ->
            Api.get config (config.apiBase ++ "/skills/" ++ name) (D.field "skill" skillDecoder) (GotSkill name)

        Nothing ->
            Cmd.none


{-| Another skill picked (or none). The same one again reads nothing.
-}
show : Maybe String -> Model -> ( Model, Cmd Msg )
show picked model =
    if picked == model.picked then
        ( model, Cmd.none )

    else
        ( { model | picked = picked, skill = opening picked }, fetchSkill model.config picked )


{-| The lobby's `skills` activity. `synced`: the list and the open skill
are read again (what is on the page stays until the answer lands, so
nothing blinks). Anything else (`requested`): the list alone, for its
`pending`.
-}
heard : String -> Model -> ( Model, Cmd Msg )
heard event model =
    ( model
    , if event == "synced" then
        Cmd.batch [ fetchList model.config, fetchSkill model.config model.picked ]

      else
        fetchList model.config
    )


{-| The skill picked is not there: its name names none, or a sync
removed it.
-}
missing : Model -> Bool
missing model =
    model.skill == Missing


{-| On a phone, a skill picked replaces the list.
-}
detailOpen : Model -> Bool
detailOpen model =
    model.picked /= Nothing



-- THE WIRE


requestDecoder : Decoder Request
requestDecoder =
    D.map3 Request
        (D.oneOf [ D.field "by" (D.nullable (D.field "name" D.string)), D.succeed Nothing ])
        (D.oneOf [ D.field "role" D.string, D.succeed "member" ])
        (D.field "at_ms" D.int)


syncDecoder : Decoder Sync
syncDecoder =
    let
        count name =
            D.oneOf [ D.field name D.int, D.succeed 0 ]

        named field =
            D.oneOf [ D.at [ "by", field ] (D.nullable (D.field "name" D.string)), D.succeed Nothing ]

        -- Who sent it, in `Workspace.Actor`'s terms: the deployer by its
        -- kind (the workspace's name for it), a builder by the server's.
        writer =
            D.map3 (\kind name for -> { kind = kind, id = Nothing, name = name, role = Nothing, for = for })
                (D.oneOf [ D.at [ "by", "agent_kind" ] D.string, D.succeed "deployer" ])
                (D.oneOf [ D.at [ "by", "name" ] D.string, D.succeed "Agent" ])
                (named "for")
    in
    D.map8 (\i commit at added changed removed unchanged by -> Sync i commit at added changed removed unchanged by)
        (D.field "id" D.int)
        (D.field "commit" D.string)
        (D.field "at_ms" D.int)
        (count "added")
        (count "changed")
        (count "removed")
        (count "unchanged")
        writer
        |> D.andThen
            (\sync ->
                D.map2 sync
                    (named "minted_by")
                    (D.oneOf [ D.field "requested" (D.nullable requestDecoder), D.succeed Nothing ])
            )


listedDecoder : Decoder Listed
listedDecoder =
    D.map6 Listed
        (D.field "name" D.string)
        (D.oneOf [ D.field "description" (D.nullable D.string), D.succeed Nothing ])
        (D.oneOf [ D.field "bytes" D.int, D.succeed 0 ])
        (D.oneOf [ D.field "file_count" D.int, D.succeed 0 ])
        (D.at [ "synced", "commit" ] D.string)
        (D.at [ "synced", "at_ms" ] D.int)


{-| `GET skills`: the skills by name (sorted here too: the rail never
depends on the order they came in), the newest sync, the pending request.
-}
listingDecoder : Decoder Listing
listingDecoder =
    D.map3 Listing
        (D.field "skills" (D.list listedDecoder) |> D.map (List.sortBy .name))
        (D.oneOf [ D.field "last_sync" (D.nullable syncDecoder), D.succeed Nothing ])
        (D.oneOf [ D.field "pending" (D.nullable requestDecoder), D.succeed Nothing ])


skillDecoder : Decoder Skill
skillDecoder =
    D.map8 Skill
        (D.field "name" D.string)
        (D.oneOf [ D.field "sha256" D.string, D.succeed "" ])
        (D.oneOf [ D.field "bytes" D.int, D.succeed 0 ])
        (D.field "text" D.string)
        (D.oneOf [ D.field "body_line" D.int, D.succeed 1 ])
        (D.oneOf [ D.at [ "frontmatter", "description" ] (D.nullable D.string), D.succeed Nothing ])
        (D.oneOf [ D.field "files" (D.list (D.map2 File (D.field "path" D.string) (D.field "size" D.int))), D.succeed [] ])
        (D.oneOf [ D.field "sync" (D.nullable syncDecoder), D.succeed Nothing ])



-- UPDATE


update : Msg -> Model -> ( Model, Cmd Msg )
update msg model =
    case msg of
        GotList (Ok listing) ->
            ( { model | list = Loaded listing }, Cmd.none )

        GotList (Err e) ->
            -- A reading again that fails keeps what the rail shows.
            case model.list of
                Loaded _ ->
                    ( model, Cmd.none )

                _ ->
                    ( { model | list = Failed (Api.errorMessage e) }, Cmd.none )

        GotSkill name result ->
            if model.picked /= Just name then
                -- An answer for a skill the reader has since left.
                ( model, Cmd.none )

            else
                case ( result, model.skill ) of
                    ( Ok skill, _ ) ->
                        ( { model | skill = Got skill }, Cmd.none )

                    ( Err e, was ) ->
                        if Api.errorCode e == "not_found" then
                            -- No skill of that name (now): a sync took
                            -- it away, or the address names none.
                            ( { model | skill = Missing }, Cmd.none )

                        else
                            case was of
                                Got _ ->
                                    ( model, Cmd.none )

                                _ ->
                                    ( { model | skill = Refused (Api.errorMessage e) }, Cmd.none )

        PressedSync ->
            if model.asking then
                ( model, Cmd.none )

            else
                ( { model | asking = True, refusal = Nothing }
                , Api.post model.config (model.config.apiBase ++ "/skills/sync-request") (Enc.object []) (D.field "pending" requestDecoder) Asked
                )

        Asked (Ok request) ->
            ( { model
                | asking = False
                , list =
                    case model.list of
                        Loaded listing ->
                            Loaded { listing | pending = Just request }

                        other ->
                            other
              }
            , Cmd.none
            )

        Asked (Err e) ->
            ( { model | asking = False, refusal = Just (Api.errorMessage e) }, Cmd.none )



-- WORDS


{-| For how long a request keeps the button away: the server takes a new
ask once the pending one is ten minutes old (docs/api.md, "Asking for a
sync"), so from then the button is back beside the words.
-}
freshFor : Int
freshFor =
    10 * 60 * 1000


isFresh : Int -> Request -> Bool
isFresh now request =
    now - request.at < freshFor


{-| The pending request in words: "Asked 2 min ago by ann: waiting for
the deployer", and once it is old enough to be asked again, "...: no
answer yet".
-}
pendingWords : Config -> Int -> Request -> String
pendingWords config now request =
    "Asked "
        ++ WTime.ago now request.at
        ++ (case request.by of
                Just name ->
                    " by " ++ name

                Nothing ->
                    ""
           )
        ++ (if isFresh now request then
                ": waiting for " ++ config.deployerName

            else
                ": no answer yet"
           )


{-| A commit as the page says it: its first seven characters.
-}
short : String -> String
short commit =
    String.left 7 commit


{-| The rail's foot: "3 skills, synced 2 h ago from 3f2a9c1".
-}
footLine : Int -> Listing -> String
footLine now listing =
    let
        n =
            List.length listing.skills

        count =
            if n == 0 then
                "No skills"

            else if n == 1 then
                "1 skill"

            else
                String.fromInt n ++ " skills"
    in
    case listing.lastSync of
        Just sync ->
            count ++ ", synced " ++ WTime.ago now sync.at ++ " from " ++ short sync.commit

        Nothing ->
            count ++ ", never synced"


{-| A skill's quiet line: "Synced from 3f2a9c1, 2 h ago, by the deployer".
-}
syncedLine : Config -> Int -> Sync -> String
syncedLine config now sync =
    "Synced from " ++ short sync.commit ++ ", " ++ WTime.ago now sync.at ++ ", by " ++ Actor.writerName config sync.by


{-| A file's size in words: "1 byte", "812 bytes", "1.4 KB", "37 KB",
"2.1 MB".
-}
size : Int -> String
size bytes =
    let
        scaled unit name =
            let
                tenths =
                    (bytes * 10 + unit // 2) // unit
            in
            if tenths < 100 then
                String.fromInt (tenths // 10) ++ "." ++ String.fromInt (modBy 10 tenths) ++ " " ++ name

            else
                String.fromInt ((bytes + unit // 2) // unit) ++ " " ++ name
    in
    if bytes == 1 then
        "1 byte"

    else if bytes < 1024 then
        String.fromInt bytes ++ " bytes"

    else if bytes < 1024 * 1024 then
        scaled 1024 "KB"

    else if bytes < 1024 * 1024 * 1024 then
        scaled (1024 * 1024) "MB"

    else
        scaled (1024 * 1024 * 1024) "GB"


{-| `SKILL.md`'s Markdown: the text from `bodyLine` on (its frontmatter
left out; lines split as the server counted them, at `\n`, `\r\n` or
`\r`), a leading byte-order mark dropped.
-}
body : Skill -> String
body skill =
    String.lines skill.text
        |> List.drop (max 0 (skill.bodyLine - 1))
        |> String.join "\n"
        |> (\words ->
                if String.startsWith "\u{FEFF}" words then
                    String.dropLeft 1 words

                else
                    words
           )



-- VIEW


type alias Context =
    { now : Int
    , pageBase : String

    -- The words a search it was opened from found (lowercase): those
    -- of its name are marked in the head, which is not the text the
    -- page's highlights mark.
    , marked : List String
    }


{-| Where they come from, for a person: said where there are none.
-}
howWords : Config -> String
howWords config =
    "A skill is a set of instructions the project's agents follow for one kind of work. Skills live in the project's repository, each at .claude/skills/<name>/SKILL.md. "
        ++ Actor.sentence config.deployerName
        ++ ", the workspace's agent, sends them here from its checkout, and Sync asks it to."


{-| The rail: its head (the section's one action, Sync, and what was said
about the last ask), the skills by name, and its foot (the last sync).
-}
railView : Context -> Model -> List (Html Msg)
railView ctx model =
    [ TwoPane.head (asking ctx model)
    , Html.div [ class "av-col-body av-kn-log", id "av-skills" ]
        [ case model.list of
            Loading ->
                Html.div [ class "av-sk-rows" ] (List.repeat 4 (Html.div [ class "av-skel av-kn-skel" ] []))

            Failed e ->
                Html.p [ class "av-kn-refused", id "av-skills-failed" ] [ Html.text e ]

            Loaded listing ->
                if List.isEmpty listing.skills then
                    -- Said once: from 1024px the content beside the rail
                    -- says it, and the rail's list is blank (the sheet
                    -- hides this); under it the rail is all there is.
                    Html.div [ class "av-sk-rows av-skills-how", id "av-skills-none" ]
                        [ Html.p [ class "av-sk-none" ] [ Html.text "No skills yet." ]
                        , Html.p [ class "av-sk-none" ] [ Html.text (howWords model.config) ]
                        ]

                else
                    Html.div [ class "av-sk-rows", id "av-skills-rows" ] (List.map (row ctx model) listing.skills)
        ]
    , Html.p [ class "av-skills-foot", id "av-skills-foot" ]
        [ Html.text
            (case model.list of
                Loaded listing ->
                    footLine ctx.now listing

                _ ->
                    ""
            )
        ]
    ]


{-| The head's one box: what was said (a refusal, or the pending request)
and the Sync button. While a request is pending and fresh the words take
the button's place too; the head's height is the frame's, so nothing
under it moves either way.
-}
asking : Context -> Model -> List (Html Msg)
asking ctx model =
    let
        pending =
            case model.list of
                Loaded listing ->
                    listing.pending

                _ ->
                    Nothing

        waiting =
            pending |> Maybe.map (isFresh ctx.now) |> Maybe.withDefault False

        said =
            case ( model.refusal, pending ) of
                ( Just words, _ ) ->
                    Html.p [ class "av-skills-said is-refused", id "av-skills-refused", A.attribute "role" "alert" ] [ Html.text words ]

                ( Nothing, Just request ) ->
                    Html.p [ class "av-skills-said", id "av-skills-pending", A.attribute "role" "status" ] [ Html.text (pendingWords model.config ctx.now request) ]

                ( Nothing, Nothing ) ->
                    Html.p [ class "av-skills-said", A.attribute "role" "status" ] []
    in
    [ said
    , -- The Search Desk, over the skills (`in=skills`).
      Html.a
        [ class "av-icon-btn av-search-door"
        , id "av-skills-search"
        , A.href (Route.toPath ctx.pageBase (Route.Search "in=skills"))
        , A.attribute "aria-label" "Search skills"
        , A.attribute "data-tip" "Search skills ( / )"
        ]
        [ Icon.icon "magnifying-glass" Icon.S20 ]
    , if waiting then
        Html.text ""

      else
        Html.button
            [ A.type_ "button"
            , class "av-btn-secondary av-skills-sync"
            , id "av-skills-sync"
            , A.disabled (model.asking || model.list == Loading)
            , A.attribute "data-tip" ("Ask " ++ model.config.deployerName ++ " to send the repository's skills again")
            , E.onClick PressedSync
            ]
            [ Html.text "Sync" ]
    ]


row : Context -> Model -> Listed -> Html Msg
row ctx model skill =
    Html.a
        [ A.href (Route.toPath ctx.pageBase (Route.Skill skill.name))
        , class "av-doc-row av-skill-row"
        , A.attribute "data-rail-row" ""
        , classList [ ( "is-selected", model.picked == Just skill.name ) ]
        , id ("av-skill-row-" ++ skill.name)
        ]
        [ Html.span [ class "av-doc-row-title av-skill-name" ] [ Html.text skill.name ]
        , case skill.description of
            Just words ->
                Html.span [ class "av-sk-desc" ] [ Html.text words ]

            Nothing ->
                Html.span [ class "av-sk-desc is-none" ] [ Html.text "No description" ]
        ]


{-| The content: the skill picked, or what goes there.
-}
contentView : Context -> Model -> List (Html Msg)
contentView ctx model =
    case ( model.picked, model.skill ) of
        ( Just _, Got skill ) ->
            skillView ctx model skill

        ( Just name, Missing ) ->
            [ head ctx name ""
            , Html.div [ class "av-pane-empty", id "av-skill-missing" ]
                [ Html.div [ class "av-empty-words" ]
                    [ Html.p [ class "av-empty-title" ] [ Html.text "No skill of that name here." ]
                    , Html.p [] [ Html.text ("This workspace holds no skill named " ++ name ++ " now: the last sync may have removed it, or the address names none.") ]
                    , Html.a [ class "av-btn-secondary", id "av-skill-missing-back", A.href (Route.toPath ctx.pageBase Route.Skills) ] [ Html.text "All skills" ]
                    ]
                ]
            ]

        ( Just name, Refused words ) ->
            [ head ctx name ""
            , Html.div [ class "av-log av-detail-log" ] [ Html.div [ class "av-detail" ] [ Html.p [ class "av-kn-refused", id "av-skill-error" ] [ Html.text words ] ] ]
            ]

        ( Just name, _ ) ->
            [ head ctx name ""
            , Html.div [ class "av-log av-detail-log" ]
                [ Html.div [ class "av-detail" ] [ Html.div [ class "av-skel av-kn-skel" ] [], Html.div [ class "av-skel av-kn-skel" ] [] ] ]
            ]

        ( Nothing, _ ) ->
            case model.list of
                Loaded listing ->
                    if List.isEmpty listing.skills then
                        [ TwoPane.empty
                            { id = "av-skills-empty"
                            , title = "No skills yet."
                            , words = howWords model.config
                            , action = Nothing
                            }
                        ]

                    else
                        [ TwoPane.empty
                            { id = "av-skills-pick"
                            , title = "Pick a skill to read it."
                            , words = "These are the skills the project's repository holds under .claude/skills, as " ++ model.config.deployerName ++ " last sent them. They are read here, and changed in the repository."
                            , action = Nothing
                            }
                        ]

                _ ->
                    []


{-| A skill's name, the words of it that a search found marked: a name
is words joined by hyphens.
-}
nameParts : List String -> String -> List (Html msg)
nameParts marked name =
    if marked == [] then
        [ Html.text name ]

    else
        String.split "-" name
            |> List.map
                (\word ->
                    if List.member (String.toLower word) marked then
                        Html.mark [ class "av-found-mark" ] [ Html.text word ]

                    else
                        Html.text word
                )
            |> List.intersperse (Html.text "-")


{-| A skill's head: its name, and under it the sync that last wrote it.
-}
head : Context -> String -> String -> Html Msg
head ctx name line =
    Html.header [ class "av-head av-detail-head av-docs-detail-head" ]
        [ Html.a
            [ class "av-icon-btn av-back av-kn-back"
            , id "av-skill-back"
            , A.href (Route.toPath ctx.pageBase Route.Skills)
            , A.attribute "aria-label" "Skills"
            , A.attribute "data-tip" "Skills"
            ]
            [ Html.span [ class "av-ico av-ico-chevron-left is-20", A.attribute "aria-hidden" "true" ] [] ]
        , Html.div [ class "av-head-main" ]
            [ Html.h2 [ class "av-head-title av-skill-title", id "av-skill-name" ] (nameParts ctx.marked name)
            , Html.div [ class "av-head-status" ] [ Html.span [ class "av-head-quiet", id "av-skill-synced" ] [ Html.text line ] ]
            ]
        ]


skillView : Context -> Model -> Skill -> List (Html Msg)
skillView ctx model skill =
    [ head ctx skill.name (skill.sync |> Maybe.map (syncedLine model.config ctx.now) |> Maybe.withDefault "")
    , Html.div [ class "av-log av-detail-log", id "av-skill-page" ]
        [ Html.article [ class "av-detail av-doc av-doc-card av-skill", id "av-skill-card" ]
            ((case skill.description of
                Just words ->
                    [ Html.p [ class "av-doc-lead av-skill-lead", id "av-skill-lead" ] [ Html.text words ] ]

                Nothing ->
                    []
             )
                ++ [ Html.div [ class "av-md", id "av-skill-body" ] (Markdown.view (body skill)) ]
                ++ filesView skill
                ++ [ recordView ctx model skill ]
            )
        ]
    ]


{-| The folder's other files: their paths and sizes, never their bytes
(the instance holds none).
-}
filesView : Skill -> List (Html msg)
filesView skill =
    if List.isEmpty skill.files then
        []

    else
        [ Html.section [ class "av-doc-foot av-skill-files", id "av-skill-files" ]
            [ Html.h3 [ class "av-agent-sub" ] [ Html.text "Other files in this skill" ]
            , Html.p [ class "av-agent-quiet" ]
                [ Html.text ("These live in the repository beside SKILL.md, under .claude/skills/" ++ skill.name ++ "/. Only their names and sizes are kept here: read them in the repository.") ]
            , Html.ul [ class "av-skill-file-list" ]
                (List.map
                    (\file ->
                        Html.li [ class "av-skill-file" ]
                            [ Html.span [ class "av-skill-file-path" ] [ Html.text file.path ]
                            , Html.span [ class "av-skill-file-size" ] [ Html.text (size file.size) ]
                            ]
                    )
                    skill.files
                )
            ]
        ]


{-| The record under a skill (decision 12): which sync wrote it, in full:
the whole commit, the agent with its chip, who made its key, who asked.
-}
recordView : Context -> Model -> Skill -> Html msg
recordView ctx model skill =
    Html.footer [ class "av-doc-foot av-skill-record", id "av-skill-record" ]
        ((case skill.sync of
            Just sync ->
                [ Html.p [ class "av-doc-meta" ]
                    ([ Html.text ("Synced " ++ WTime.ago ctx.now sync.at ++ " by ")
                     , Actor.writerView model.config sync.by
                     ]
                        ++ (case sync.mintedBy of
                                Just person ->
                                    [ Html.text (" (its key made by " ++ person ++ ")") ]

                                Nothing ->
                                    []
                           )
                        ++ (case sync.requested of
                                Just request ->
                                    [ Html.text
                                        (", asked for by "
                                            ++ (case request.by of
                                                    Just person ->
                                                        person ++ ", " ++ request.role ++ " then"

                                                    Nothing ->
                                                        "someone since gone"
                                               )
                                        )
                                    ]

                                Nothing ->
                                    []
                           )
                        ++ [ Html.text "." ]
                    )
                , Html.p [ class "av-doc-meta av-skill-sha" ] [ Html.text "Commit ", Html.code [] [ Html.text sync.commit ] ]
                ]

            Nothing ->
                []
         )
            ++ [ Html.p [ class "av-doc-meta av-skill-sha" ]
                    [ Html.text ("SKILL.md, " ++ size skill.bytes ++ ", sha256 "), Html.code [] [ Html.text skill.sha256 ] ]
               ]
        )


{-| What was asked to be changed and was not, and why, when this is that answer:
for a page that is gone by then (`Workspace.Page.receive`).
-}
lost : Msg -> Maybe String
lost msg =
    case msg of
        Asked r ->
            Api.lost "the sync was not asked for" r

        _ ->
            Nothing
