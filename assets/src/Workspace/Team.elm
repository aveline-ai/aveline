module Workspace.Team exposing (Event, Member, Model, Msg(..), Out(..), contentView, eventWords, init, lost, railView, refresh, show, update)

{-| Team (`<base>/team`, `<base>/team/<user id>`), a section on the shared
frame (`Ui.TwoPane`): the rail lists the workspace's members (name, role,
when they joined, who invited them; the reader marked "you"); the content
is the member picked.

  - **An owner** promotes a member to owner, demotes an owner to member
    (never the last owner: the server answers `last_owner` and the page
    says so plainly) and removes a member; and reads the workspace's
    membership history (`GET members/events`: who joined, left, was
    removed, promoted or demoted, by whom, when).
  - **Anyone**, on their own row: Leave this workspace.

Every change is the server's to decide; the page asks and redraws.

-}

import Html exposing (Html)
import Html.Attributes as A exposing (class, classList, id)
import Html.Events as E
import Json.Decode as D
import Json.Encode as Enc
import Ui.Person as Person
import Workspace.Config exposing (Config)
import Workspace.Http as Api
import Workspace.Route as Route
import Workspace.Time as WTime


type alias Member =
    { id : String
    , name : String
    , role : String
    , joinedAt : Int
    , invitedBy : Maybe String
    , photo : Maybe Int
    }


type alias Event =
    { kind : String
    , user : String
    , by : Maybe String
    , fromRole : Maybe String
    , toRole : Maybe String
    , at : Int
    }


type Load a
    = Loading
    | Loaded a
    | Failed String


{-| What the picked member's controls are doing.
-}
type Acting
    = Idle
    | ConfirmRemove
    | ConfirmLeave
    | Busy


type alias Model =
    { config : Config
    , members : Load (List Member)
    , events : Load (List Event)
    , picked : Maybe String
    , acting : Acting
    , error : Maybe String
    }


type Msg
    = GotMembers (Result Api.Error (List Member))
    | GotEvents (Result Api.Error (List Event))
    | SetRole String String
    | AskRemove
    | Remove String
    | AskLeave
    | Leave
    | Cancel
    | Done (Result Api.Error ())
    | LeftIt (Result Api.Error ())


{-| What the page is asked to do: nothing, or the reader left the
workspace (the shell goes home).
-}
type Out
    = NoOut
    | Left


init : Config -> Bool -> Maybe String -> ( Model, Cmd Msg )
init config owner picked =
    ( { config = config, members = Loading, events = Loading, picked = picked, acting = Idle, error = Nothing }
    , fetch config owner
    )


fetch : Config -> Bool -> Cmd Msg
fetch config owner =
    Cmd.batch
        [ Api.get config (config.apiBase ++ "/members") (D.field "members" (D.list memberDecoder)) GotMembers
        , if owner then
            Api.get config (config.apiBase ++ "/members/events") (D.field "events" (D.list eventDecoder)) GotEvents

          else
            Cmd.none
        ]


{-| Read the members (and, for an owner, the history) again: a role
changed, someone joined or left.
-}
refresh : Bool -> Model -> ( Model, Cmd Msg )
refresh owner model =
    ( model, fetch model.config owner )


{-| Another member picked (or none).
-}
show : Maybe String -> Model -> Model
show picked model =
    { model | picked = picked, acting = Idle, error = Nothing }


memberDecoder : D.Decoder Member
memberDecoder =
    D.map6 Member
        (D.field "id" D.string)
        (D.field "name" D.string)
        (D.field "role" D.string)
        (D.oneOf [ D.field "joined_at_ms" D.int, D.succeed 0 ])
        (D.oneOf [ D.field "invited_by" (D.nullable (D.field "name" D.string)), D.succeed Nothing ])
        (D.oneOf [ D.field "photo" (D.nullable D.int), D.succeed Nothing ])


eventDecoder : D.Decoder Event
eventDecoder =
    D.map6 Event
        (D.field "kind" D.string)
        (D.oneOf [ D.at [ "user", "name" ] D.string, D.succeed "Someone" ])
        (D.oneOf [ D.field "by" (D.nullable (D.field "name" D.string)), D.succeed Nothing ])
        (D.oneOf [ D.field "from_role" (D.nullable D.string), D.succeed Nothing ])
        (D.oneOf [ D.field "to_role" (D.nullable D.string), D.succeed Nothing ])
        (D.field "at_ms" D.int)


update : Bool -> Msg -> Model -> ( Model, Cmd Msg, Out )
update owner msg model =
    case msg of
        GotMembers (Ok members) ->
            ( { model | members = Loaded members }, Cmd.none, NoOut )

        GotMembers (Err e) ->
            ( { model | members = Failed (Api.errorMessage e) }, Cmd.none, NoOut )

        GotEvents (Ok events) ->
            ( { model | events = Loaded events }, Cmd.none, NoOut )

        GotEvents (Err _) ->
            ( { model | events = Failed "" }, Cmd.none, NoOut )

        SetRole user role ->
            ( { model | acting = Busy, error = Nothing }
            , Api.post model.config (model.config.apiBase ++ "/members/" ++ user ++ "/role") (Enc.object [ ( "role", Enc.string role ) ]) (D.succeed ()) Done
            , NoOut
            )

        AskRemove ->
            ( { model | acting = ConfirmRemove, error = Nothing }, Cmd.none, NoOut )

        Remove user ->
            ( { model | acting = Busy, error = Nothing }
            , Api.send model.config "DELETE" (model.config.apiBase ++ "/members/" ++ user) Nothing (D.succeed ()) Done
            , NoOut
            )

        AskLeave ->
            ( { model | acting = ConfirmLeave, error = Nothing }, Cmd.none, NoOut )

        Leave ->
            ( { model | acting = Busy, error = Nothing }
            , Api.post model.config (model.config.apiBase ++ "/leave") (Enc.object []) (D.succeed ()) LeftIt
            , NoOut
            )

        Cancel ->
            ( { model | acting = Idle, error = Nothing }, Cmd.none, NoOut )

        Done (Ok ()) ->
            ( { model | acting = Idle }, fetch model.config owner, NoOut )

        Done (Err e) ->
            ( { model | acting = Idle, error = Just (refusal e) }, Cmd.none, NoOut )

        LeftIt (Ok ()) ->
            ( { model | acting = Idle }, Cmd.none, Left )

        LeftIt (Err e) ->
            ( { model | acting = Idle, error = Just (refusal e) }, Cmd.none, NoOut )


{-| A refusal in words: the last owner's said plainly.
-}
refusal : Api.Error -> String
refusal e =
    if Api.errorCode e == "last_owner" then
        "A workspace always has an owner: make someone else an owner first."

    else
        Api.errorMessage e


roleLabel : String -> String
roleLabel role =
    if role == "owner" then
        "Owner"

    else
        "Member"


{-| A history line in words: "ann promoted bo to owner".
-}
eventWords : Event -> String
eventWords e =
    let
        by =
            Maybe.withDefault "Someone" e.by
    in
    case e.kind of
        "joined" ->
            e.user
                ++ " joined"
                ++ (case e.by of
                        Just inviter ->
                            if inviter /= e.user then
                                ", invited by " ++ inviter

                            else
                                ""

                        Nothing ->
                            ""
                   )

        "left" ->
            e.user ++ " left"

        "removed" ->
            by ++ " removed " ++ e.user

        "promoted" ->
            by ++ " made " ++ e.user ++ " an owner"

        "demoted" ->
            by ++ " made " ++ e.user ++ " a member"

        other ->
            e.user ++ " " ++ other


{-| What the page knows that Team is drawn with. `photo`: where a member's
photo is read, by what the page has heard of them, newer than the list here.
-}
type alias Ctx =
    { owner : Bool
    , me : String
    , now : Int
    , pageBase : String
    , photo : { id : String, photo : Maybe Int } -> Maybe String
    }


shown : Ctx -> Member -> Person.Shown
shown ctx m =
    { id = m.id, name = m.name, src = ctx.photo { id = m.id, photo = m.photo } }


{-| The rail: its head (how many members, and for an owner a quiet way to
where invite links are made: Settings, Members and invites), then the
members.
-}
railView : Ctx -> Model -> List (Html Msg)
railView ctx model =
    [ Html.div [ class "av-col-head av-team-head" ]
        [ Html.span [ class "av-col-meta" ]
            [ Html.text
                (case model.members of
                    Loaded ms ->
                        String.fromInt (List.length ms)
                            ++ (if List.length ms == 1 then
                                    " member"

                                else
                                    " members"
                               )

                    _ ->
                        "Members"
                )
            ]
        , if ctx.owner then
            Html.a
                [ A.href (Route.toPath ctx.pageBase Route.Settings)
                , class "av-team-invite"
                , id "av-team-invite"
                , A.attribute "data-tip" "Invite links are made in Settings, Members and invites"
                ]
                [ Html.text "Invite people" ]

          else
            Html.text ""
        ]
    , Html.div [ class "av-col-body av-kn-log", id "av-team" ]
        [ Html.div [ class "av-kn" ]
            (case model.members of
                Loading ->
                    List.repeat 3 (Html.div [ class "av-skel" ] [])

                Failed e ->
                    [ Html.p [ class "av-kn-refused" ] [ Html.text e ] ]

                Loaded ms ->
                    List.map (memberRow ctx model) ms
            )
        ]
    ]


memberRow : Ctx -> Model -> Member -> Html Msg
memberRow ctx model m =
    Html.a
        [ A.href (Route.toPath ctx.pageBase (Route.TeamMember m.id))
        , class "av-doc-row av-member-row"
        , A.attribute "data-rail-row" ""
        , classList [ ( "is-selected", model.picked == Just m.id ) ]
        , id ("av-member-" ++ m.id)
        ]
        [ Person.view Person.S32 (shown ctx m)
        , Html.span [ class "av-doc-row-title" ]
            [ Html.text m.name
            , if m.id == ctx.me then
                Html.span [ class "av-member-you" ] [ Html.text " (you)" ]

              else
                Html.text ""
            ]
        , Html.span [ class "av-doc-row-meta" ]
            [ Html.span [ class "av-role", classList [ ( "is-owner", m.role == "owner" ) ] ] [ Html.text (String.toUpper m.role) ]
            , Html.text
                (" joined "
                    ++ WTime.ago ctx.now m.joinedAt
                    ++ (case m.invitedBy of
                            Just inviter ->
                                " · invited by " ++ inviter

                            Nothing ->
                                ""
                       )
                )
            ]
        ]


contentView : Ctx -> Model -> List (Html Msg)
contentView ctx model =
    let
        picked =
            case model.members of
                Loaded ms ->
                    model.picked |> Maybe.andThen (\p -> List.filter (\m -> m.id == p) ms |> List.head)

                _ ->
                    Nothing
    in
    case picked of
        Just m ->
            [ Html.header [ class "av-head av-detail-head" ]
                [ Html.a [ A.href (Route.toPath ctx.pageBase Route.Team), class "av-icon-btn av-back", A.attribute "aria-label" "Team" ] [ Html.span [ class "av-ico av-ico-chevron-left is-20", A.attribute "aria-hidden" "true" ] [] ]
                , Html.div [ class "av-head-main" ]
                    [ Html.h2 [ class "av-head-title", id "av-member-name" ] [ Html.text m.name ]
                    , Html.div [ class "av-head-status" ] [ Html.span [ class "av-head-quiet" ] [ Html.text (roleLabel m.role ++ " · joined " ++ WTime.ago ctx.now m.joinedAt) ] ]
                    ]
                ]
            , Html.div [ class "av-log av-detail-log" ]
                [ Html.div [ class "av-detail av-member", id "av-member-page" ]
                    (memberFacts ctx m ++ controls ctx model m)
                ]
            ]

        Nothing ->
            [ Html.div [ class "av-log av-detail-log" ]
                [ Html.div [ class "av-detail av-member" ]
                    (Html.p [ class "av-agent-quiet", id "av-team-pick" ]
                        [ Html.text "Pick a member to see them. Owners make and change owners; a new member joins through an invite link (Settings, Members and invites)." ]
                        :: (if ctx.owner then
                                historyView ctx model

                            else
                                []
                           )
                    )
                ]
            ]


memberFacts : Ctx -> Member -> List (Html msg)
memberFacts ctx m =
    [ Person.view Person.S96 (shown ctx m)
    , Html.p [ class "av-member-fact" ]
        [ Html.span [ class "av-role", classList [ ( "is-owner", m.role == "owner" ) ] ] [ Html.text (String.toUpper m.role) ]
        , Html.text
            (case m.invitedBy of
                Just inviter ->
                    " Invited by " ++ inviter ++ "."

                Nothing ->
                    ""
            )
        ]
    ]


controls : Ctx -> Model -> Member -> List (Html Msg)
controls ctx model m =
    let
        busy =
            model.acting == Busy

        errorLine =
            Html.p [ class "av-doc-error-line", id "av-member-error", A.attribute "role" "alert" ] [ Html.text (Maybe.withDefault "" model.error) ]
    in
    (if ctx.owner then
        [ Html.div [ class "av-agent-token-row" ]
            [ if m.role == "owner" then
                Html.button [ A.type_ "button", class "av-agent-btn", id "av-member-demote", A.disabled busy, E.onClick (SetRole m.id "member") ] [ Html.text "Make a member" ]

              else
                Html.button [ A.type_ "button", class "av-agent-btn is-primary", id "av-member-promote", A.disabled busy, E.onClick (SetRole m.id "owner") ] [ Html.text "Make an owner" ]
            , if m.id /= ctx.me then
                Html.button [ A.type_ "button", class "av-link-btn", id "av-member-remove", A.disabled busy, E.onClick AskRemove ] [ Html.text "Remove from the workspace" ]

              else
                Html.text ""
            ]
        , if model.acting == ConfirmRemove then
            Html.div [ class "av-agent-confirm" ]
                [ Html.p [ class "av-agent-warn" ] [ Html.text ("Remove " ++ m.name ++ "? They lose this workspace at once, and their agent keys here stop.") ]
                , Html.div [ class "av-agent-token-row" ]
                    [ Html.button [ A.type_ "button", class "av-agent-btn is-primary", id "av-member-remove-yes", E.onClick (Remove m.id) ] [ Html.text "Remove" ]
                    , Html.button [ A.type_ "button", class "av-agent-btn", E.onClick Cancel ] [ Html.text "Keep them" ]
                    ]
                ]

          else
            Html.text ""
        ]

     else
        []
    )
        ++ (if m.id == ctx.me then
                [ if model.acting == ConfirmLeave then
                    Html.div [ class "av-agent-confirm" ]
                        [ Html.p [ class "av-agent-warn" ] [ Html.text "Leave this workspace? You lose it at once; an owner can invite you back." ]
                        , Html.div [ class "av-agent-token-row" ]
                            [ Html.button [ A.type_ "button", class "av-agent-btn is-primary", id "av-member-leave-yes", E.onClick Leave ] [ Html.text "Leave" ]
                            , Html.button [ A.type_ "button", class "av-agent-btn", E.onClick Cancel ] [ Html.text "Stay" ]
                            ]
                        ]

                  else
                    Html.button [ A.type_ "button", class "av-link-btn", id "av-member-leave", A.disabled busy, E.onClick AskLeave ] [ Html.text "Leave this workspace" ]
                ]

            else
                []
           )
        ++ [ errorLine ]


historyView : Ctx -> Model -> List (Html Msg)
historyView ctx model =
    case model.events of
        Loaded events ->
            [ Html.h3 [ class "av-agent-sub" ] [ Html.text "Who joined, left and changed role" ]
            , if List.isEmpty events then
                Html.p [ class "av-agent-quiet" ] [ Html.text "Nothing yet." ]

              else
                Html.ul [ class "av-member-events", id "av-team-events" ]
                    (List.map
                        (\e -> Html.li [] [ Html.text (eventWords e), Html.span [ class "av-member-when" ] [ Html.text (" · " ++ WTime.ago ctx.now e.at) ] ])
                        events
                    )
            ]

        _ ->
            []


{-| What was asked to be changed and was not, and why, when this is that answer:
for a page that is gone by then (`Workspace.Page.receive`).
-}
lost : Msg -> Maybe String
lost msg =
    case msg of
        Done r ->
            Api.lost "a member was not changed" r

        LeftIt r ->
            Api.lost "you did not leave" r

        _ ->
            Nothing
