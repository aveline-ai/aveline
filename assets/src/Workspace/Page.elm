port module Workspace.Page exposing
    ( Model
    , Msg(..)
    , Out(..)
    , Row(..)
    , behind
    , chips
    , compose
    , draftKeys
    , faces
    , init
    , leave
    , liveVersion
    , lost
    , mentionChoices
    , notSent
    , open
    , outgoing
    , ownOnline
    , ownPhoto
    , ownZone
    , pendingHere
    , photoAsk
    , photoIs
    , receive
    , refChoices
    , rows
    , rowsWith
    , strip
    , subscriptions
    , threadsOf
    , typingWords
    , update
    , view
    , withConfig
    , written
    )

{-| The Workspace page: the owners and the members talk with the
development agent in threads. Phone: the list, then a thread full-screen
with a back arrow; from 1024px the two side by side. A thread is rows
grouped by author with names and times, day separators, images in
reserved boxes that open in the viewer (`Workspace.Viewer`: every image of
the thread, left and right, zoom and pan), the agent's status pinned under
the title, its quick replies (or the role's shortcuts) as chips over the
composer, and approval cards only an owner answers (any of them, once).

People talk to people too: a message that tags a role-holder (`@name`) is
an aside, drawn with its tags as chips and quietly marked as not sent to
the agent (the composer says so before it is sent, and offers the
Workspace's people as `@` is typed, and its threads as `#` is typed: a
reference, `#12`, drawn as a chip with the thread's title, a link to it); anyone may react to a message with one
of the server's set; and while someone types in the open thread the
others see their name and three dots over the composer.

Live through `assets/js/workspace.js` (one socket, the lobby and the open
thread), sending through `Config.apiBase`. Every door is the server's to
refuse: a 404 is drawn as the host's unknown page (`NotFound`).

A host embeds it as any page of its own: `init` on a Workspace address
(`Workspace.Route`), `open` on another one while the page is up, `update`
(whose `Out` asks the host to navigate, or to show its unknown page),
`view`, `subscriptions`, and `leave` when the reader goes elsewhere.

-}

import Browser.Dom
import Browser.Events
import Dict
import File exposing (File)
import File.Select
import Html exposing (Html)
import Html.Attributes as A exposing (class, classList, id)
import Html.Events as E
import Html.Keyed as Keyed
import Json.Decode as D
import Json.Encode as Enc
import Process
import Set exposing (Set)
import Task
import Time
import Ui.Field as Field
import Ui.Person as Person
import Ui.Pin as Pin
import Ui.TwoPane as TwoPane
import Workspace.Actor as Actor
import Workspace.Api as W exposing (Author(..), Image, Message, Shortcut, Thread)
import Workspace.Archive as Archive
import Workspace.Busy as Busy
import Workspace.Camera as WorkspaceCamera
import Workspace.Composer as Composer
import Workspace.Config as Config exposing (Config)
import Workspace.DocDraft as DocDraft
import Workspace.DocsMenus as DocsMenus
import Workspace.DocsPane as Docs
import Workspace.Follow as Follow
import Workspace.Form as Form
import Workspace.Http as Api
import Workspace.Icon as Icon
import Workspace.Logo as Logo
import Workspace.Online as Online exposing (Online)
import Workspace.PersonCard as PersonCard
import Workspace.PersonHover as PersonHover
import Workspace.QueriesPane as Q
import Workspace.Reading as Reading
import Workspace.Releases as R
import Workspace.Review as Review
import Workspace.Route as Route
import Workspace.Search.Address as Address
import Workspace.Search.Api as SApi
import Workspace.Search.Back as Back
import Workspace.Search.Desk as Desk
import Workspace.Search.Select as Select
import Workspace.SearchAddress as SearchAddress
import Workspace.SearchLines as SearchLines
import Workspace.Sections as Sections
import Workspace.Settings as Settings
import Workspace.Since as Since exposing (Since)
import Workspace.Skills as Skills
import Workspace.TagFilter exposing (Key)
import Workspace.Team as Team
import Workspace.Text as Text
import Workspace.ThreadList as TL
import Workspace.Time exposing (clock, month, weekday)
import Workspace.Viewer as Viewer



-- PORTS


{-| Elm to JS: in the element `root`, mark `words` (the browser's own
highlights: the text is not changed), and when `n` is new bring
`message` (else the first mark) into view; `row`: a result's row to keep
in its list's view. No words: the marks are taken away.
-}
port workspaceFind : Desk.Find -> Cmd msg


{-| The Search Desk's pane (`workspace.js`): "pageup", "pagedown",
"halfup" and "halfdown" scroll it; "hold" keeps what is on its screen
where it is while a page of older messages is drawn above.
-}
port workspaceDesk : String -> Cmd msg


{-| Elm to JS: join the workspace's lobby (`<topic>:lobby`) and a thread
(`<topic>:t:<id>`; 0: none). A new topic leaves the old workspace's
channels first.
-}
port workspaceOpen : { topic : String, thread : Int } -> Cmd msg


port workspaceClose : () -> Cmd msg


port workspaceScroll : String -> Cmd msg


port workspaceFocus : String -> Cmd msg


{-| Elm to JS, as rows change places: what has the focus has it after they
are drawn again (a row moved in the page loses it), unless the reader has
put it elsewhere.
-}
port workspaceKeep : () -> Cmd msg


port workspaceIn : (D.Value -> msg) -> Sub msg


{-| Elm to JS: the reader is typing in the open thread (`typing` up its
channel; sent at most once every 2.5 s while they type).
-}
port workspaceTyping : () -> Cmd msg


{-| The viewer's history entry (`workspace_viewer.js`): "open" pushes one at the
same address, so the browser's Back closes the viewer ("viewer-back" on
`workspaceIn`); "close" goes back over it; "forget" leaves it (the page
moved on by itself).
-}
port workspaceViewer : String -> Cmd msg


{-| Docs: whether a draft has unsaved words (`workspace.js` then asks the
browser to warn before the tab closes).
-}
port workspaceGuard : Bool -> Cmd msg


{-| A half-answered form kept in this browser (`localStorage`): a value
of "" forgets it.
-}
port workspaceStash : { key : String, value : String } -> Cmd msg


{-| Ask for a kept form: `workspace.js` answers on `workspaceIn` as
`{type: "stash", payload: {key, value}}`.
-}
port workspaceUnstash : String -> Cmd msg



-- MODEL


type Load
    = Loading
    | Ready
    | Missing
    | Failed


type alias Attachment =
    { file : File
    , url : String
    }


{-| A message on its way: drawn at once, swapped for the real one when it
lands (by its `ref`), or marked failed with a retry.
-}
type alias Pending =
    { ref : String
    , text : String
    , files : List File
    , urls : List String
    , failed : Bool
    , at : Int

    -- the thread it was written in (none: a new thread's first message)
    , thread : Maybe Int

    -- How many times it has gone again by itself (`Workspace.Busy`).
    , tries : Int
    }


type alias Open =
    { thread : Thread
    , messages : List Message
    , more : Bool

    -- "Earlier" asked for, by the number of the read (`Workspace.Since`): the
    -- one answer taken.
    , older : Maybe Int

    -- Older messages that stayed when the thread was read again are read
    -- again too, a page at a time: the one on its way, the same.
    , again : Maybe Int

    -- The newest message here as the socket dropped, until the thread is read
    -- again: after it there may be some nobody here heard.
    , sure : Maybe Int

    -- A doc's changes recorded against the thread: quiet lines in the flow.
    , docEvents : List W.DocEvent

    -- The agents' searches recorded against the thread: quiet lines too,
    -- neighbours folded (`Workspace.SearchLines`); `unfolded`, the folds
    -- the reader opened, each by its first search.
    , searches : List SearchLines.Search
    , unfolded : Set Int

    -- The thread's record (docs/client.md, "The archive card"): when and by
    -- whom it was archived, its summary and questions.
    , record : Maybe W.Record
    }


{-| Someone typing in the open thread, until when (the receiver's clock:
five seconds after the last word that they are).
-}
type alias Typist =
    { id : String
    , name : String
    , until : Int
    }


type alias Model =
    { config : Config
    , selected : Maybe Int

    -- The threads' list (`Workspace.ThreadList`): which threads it shows,
    -- its menu (open: the row the focus is on), its search, and the
    -- records of the archived threads it has read, by thread id
    , listView : TL.View
    , listMenu : Maybe TL.View
    , records : Dict.Dict Int W.Record
    , releasesOpen : Bool

    -- Team (`Workspace.Team`), while its address is open
    , team : Maybe Team.Model

    -- Skills (`Workspace.Skills`), while its address is open
    , skills : Maybe Skills.Model

    -- The lobby closed under the page: the next 404 means the reader is no
    -- longer in this workspace (removed, or left in another tab)
    , leaving : Bool

    -- The last read asked because who is here changed: the unknown answer
    -- to it says the reader is who left
    , membersAsked : Maybe Int

    -- The workspace's settings (`Workspace.Settings`), while their address
    -- is open: the deployer's key lives here, shown once
    , settings : Maybe Settings.Model
    , moving : Bool
    , releases : Maybe R.Page
    , releasesOlder : List R.Release
    , releasesMore : Maybe Int
    , releasesLoadingOlder : Bool
    , releasesFailed : Bool
    , composing : Bool
    , listLoad : Load
    , threadLoad : Load
    , role : String

    -- What was heard or done since each read was sent (`Workspace.Since`).
    , since : Since
    , me : String
    , shortcuts : List Shortcut
    , threads : List Thread
    , listMore : Maybe String
    , listPaged : Bool
    , loadingMore : Bool
    , current : Maybe Open
    , atBottom : Bool

    -- what `workspace.js` measures of the composer's pane (`Workspace.Composer`)
    , seen : Composer.Seen

    -- the words left in the other threads' boxes (0: the new thread's),
    -- the page's own copy of what the device keeps
    , drafts : Dict.Dict Int String
    , touched : Set Int
    , asked : Set Int
    , left : Dict.Dict Int (List Composer.Unsent)
    , below : Int
    , arrived : Set Int
    , draft : String
    , attachments : List Attachment
    , pending : List Pending
    , nextRef : Int

    -- The image viewer (`Workspace.Viewer`): the open image's id, and
    -- which images have loaded or failed (the stage's spinner, its quiet
    -- line)
    , viewer : Maybe Int
    , viewerLoaded : Set Int
    , viewerFailed : Set Int

    -- The size each of the viewer's stages last said it has, and the
    -- mode the reader chose for the open image (`Viewer.look`): the
    -- choice goes when the viewer moves to another image, the sizes
    -- when it closes.
    , viewerStages : Viewer.Stages
    , viewerChosen : Maybe Viewer.Mode
    , answering : Maybe Int
    , renaming : Maybe String
    , now : Int
    , zone : Time.Zone
    , dragging : Bool

    -- Whether the tab shows.
    , visible : Bool

    -- Marked read once somebody sees it (`Workspace.Reading`).
    , unseen : Bool

    -- Whether the lobby was joined since the page began.
    , joined : Bool

    -- Why the last pin pressed is back as it was, or what was not done in
    -- the workspace before this one.
    , said : Maybe String
    , notice : Maybe String

    -- Where the bar's camera took its picture ("Page: /games/123456 ·
    -- 390×844 · dark"): a chip over the new thread's
    -- composer, sent under the words (`compose`)
    , context : Maybe String

    -- The Workspace's people (whom `@` tags), the reactions there are, who
    -- is typing in the open thread, when the reader last said they were,
    -- the message whose reactions are open, and the `@` picker's choice
    -- (and whether Escape put it away until the words change)
    , people : List W.Someone
    , online : Online
    , reactionKinds : List W.ReactionKind
    , typing : List Typist
    , typedAt : Int
    , reacting : Maybe Int
    , mentionAt : Int
    , mentionShut : Bool

    -- Who reacted, held open by a long press on a reaction chip (a touch
    -- screen; `workspace.js`): the chip and where it is on screen
    , who : Maybe Who

    -- A person's card, pinned over the thread, and the one under the mouse
    , card : Maybe PersonCard.Open
    , hover : PersonHover.Model

    -- The `#` picker's threads beyond the list's (the open and archived
    -- ones together, asked once, the first time `#` is typed)
    , refThreads : List Thread
    , refAsked : Bool

    -- The `#` picker's docs, views and saved queries (`( kind, key, title )`),
    -- asked once with the threads.
    , refLinks : List ( String, String, String )

    -- Docs (docs/workspace.md, "Docs"): the pane while a docs address is
    -- open; kept (its drafts with it) while the page is up
    , docs : Maybe Docs.Model

    -- The runs the charts in messages share (`Workspace.QueriesPane`'s:
    -- asked when a chart comes into view, the run door's cache and budget).
    , chat : Q.Model

    -- The forms being answered here (by form id): their step and picks.
    , formDrafts : Dict.Dict Int Form.Draft

    -- The reader's reviews of mock grids being written here (by the
    -- grid's message, `Workspace.Review`), whether the viewer's tray is
    -- open, and the control that opened the viewer when it was not the
    -- image's own thumbnail (the focus goes back to it).
    , reviewDrafts : Dict.Dict Int Review.Draft

    -- A random id for the next draft of each grid's review, minted by
    -- this browser (`workspace.js`, with every answer about a kept
    -- draft): a draft takes it as it starts, and it is spent once that
    -- draft is sent
    , reviewIds : Dict.Dict Int String
    , reviewTray : Bool

    -- The note of the viewer's cell has the focus: the cell, what its
    -- note said before, and whether this is a phone (`Review.Noting`),
    -- where the dock is then the note alone under the image.
    , reviewNoting : Maybe Review.Noting

    -- An archived thread's summary and questions being rewritten in its head
    -- (`Workspace.Archive`), and whether "Archive?" is on its way.
    , recordEdit : Maybe Archive.Draft
    , archiveAsking : Bool

    -- The viewer's mini-map drawn at a finger's size (on a phone, where it
    -- is small until it is tapped).
    , viewerMap : Bool
    , viewerFrom : Maybe String
    , docsOpen : Bool

    -- The Search Desk (`Workspace.Search.Desk`), kept for the page's
    -- life: drawn over the page while the address names it. `at`: the
    -- address as it is; `deskCame`: where the Desk was opened from in
    -- this visit; `pageSeen`: somebody sees the tab (`visible` is that
    -- and the Desk not over the page). `finding`: the thread opened from
    -- the Desk, with its strip.
    , desk : Desk.Model
    , at : Route.Route
    , deskCame : Maybe String
    , pageSeen : Bool
    , finding : Maybe Finding
    , docFinding : Maybe DocFinding

    -- The release picked in the Releases list (its version); none: the
    -- newest is shown on a wide screen, the list on a phone
    , releasePick : Maybe String
    }


{-| A thread opened from the Search Desk: the message it was opened at,
the search (its address, to go back; the words as the server read
them), the thread's matching messages once known, and the Desk's
results in their order (for "next result").
-}
type alias Finding =
    { thread : Int
    , message : Maybe Int
    , back : String
    , q : String
    , from : Maybe String
    , matches : Maybe SApi.Matches
    , results : List Select.Row
    , shown : Maybe Int

    -- Which asking of the marks brought it into view (`workspaceFind`'s
    -- `n`): said again, the pane is marked and not moved.
    , n : Int
    }


{-| A doc opened from the Search Desk: the search (its address, to go
back; its words), the words to mark in the doc, and the Desk's results
in their order (for "next result").
-}
type alias DocFinding =
    { -- the doc or the skill read
      pick : Address.Pick
    , back : String
    , q : String
    , words : List String
    , results : List Select.Row
    , n : Int
    }


type alias Who =
    { messageId : Int
    , reaction : String
    , x : Float
    , right : Float
    , top : Float
    , bottom : Float
    , vw : Float
    }


type Out
    = NoOut
    | Go String
    | NotFound
    | LogOutEverywhere
      -- the reader is no longer in this workspace: removed, or they left
    | Gone
      -- the reader's role here changed (`role` on their channels)
    | RoleChanged String
      -- the workspace's logo changed (its version; Nothing: removed)
    | LogoChanged (Maybe Int)
      -- the address replaced (no new entry): the Search Desk's own
    | Replace String
      -- the browser's Back, one step: Escape in the Search Desk
    | GoBack


{-| A Workspace address under the host's base (`Config.pageBase`).
-}
pathTo : Model -> Route.Route -> String
pathTo model route =
    Route.toPath model.config.pageBase route


{-| The thread a Workspace address names, if any.
-}
selectedOf : Route.Route -> Maybe Int
selectedOf at =
    case at of
        Route.Thread id ->
            Just id

        _ ->
            Nothing


{-| A workspace's page from its start. What the one before was guarded for
(words not saved, a move not answered) went with it: from one workspace
straight to another, `leave` does not run.
-}
init : Config -> Route.Route -> ( Model, Cmd Msg )
init config at =
    let
        ( model, cmd ) =
            initPlain config at

        ( withPanel, panelCmd ) =
            panelFor at model

        ( withDocs, docsCmd ) =
            docsFor at withPanel

        ( withDesk, deskCmd ) =
            deskFor at withDocs
    in
    ( withDesk, Cmd.batch [ workspaceGuard False, cmd, panelCmd, docsCmd, deskCmd ] )


{-| The Docs pane (`Route.Docs`) is up while the address names it; the
pane itself (its list, its drafts) is kept for the page's life, so
leaving the editor and coming back finds the words.
-}
docsFor : Route.Route -> Model -> ( Model, Cmd Msg )
docsFor at model =
    let
        start docsAt =
            case model.docs of
                Just d ->
                    let
                        ( next, cmd ) =
                            Docs.show (docsContext model) docsAt d
                    in
                    ( { model | docs = Just next, docsOpen = True, composing = False, releasesOpen = False }, Cmd.map DocsMsg cmd )

                Nothing ->
                    let
                        ( next, cmd ) =
                            Docs.init (docsContext model) docsAt
                    in
                    ( { model | docs = Just next, docsOpen = True, composing = False, releasesOpen = False }, Cmd.map DocsMsg cmd )
    in
    case at of
        Route.Docs docsAt ->
            start docsAt

        _ ->
            ( { model | docsOpen = False }, Cmd.none )


{-| What the Docs pane is told: where things are, the time, and the
page's focus, guard and keep ports.
-}
docsContext : Model -> Docs.Context
docsContext model =
    { config = model.config
    , now = model.now
    , focus = workspaceFocus
    , guard = workspaceGuard
    , stash = workspaceStash
    , unstash = workspaceUnstash
    , keep = workspaceKeep ()
    , seen = model.visible && onDocs model
    , faces = faces model
    }


knownThreads : Model -> List Thread
knownThreads model =
    (Maybe.map .thread model.current |> Maybe.map List.singleton |> Maybe.withDefault [])
        ++ model.threads
        ++ model.refThreads


threadTitle : Model -> Int -> Maybe String
threadTitle model id =
    knownThreads model
        |> List.filter (\t -> t.id == id)
        |> List.head
        |> Maybe.map .title


{-| The settings (`Route.Settings`, and "My agent"'s address, which
shows them), Team (`Route.Team`, `Route.TeamMember`) and Skills
(`Route.Skills`, `Route.Skill`) are open while the address names them;
each is kept while it stays open.
-}
panelFor : Route.Route -> Model -> ( Model, Cmd Msg )
panelFor at model =
    let
        ( settings, settingsCmd ) =
            case ( at == Route.Settings || at == Route.MyAgent, model.settings ) of
                ( True, Just kept ) ->
                    -- A navigation, even to the settings again: what was
                    -- shown once is gone.
                    ( Just (Settings.forgetShown kept), Cmd.none )

                ( True, Nothing ) ->
                    Settings.init model.config |> Tuple.mapBoth Just (Cmd.map SettingsMsg)

                ( False, _ ) ->
                    ( Nothing, Cmd.none )

        picked =
            case at of
                Route.TeamMember m ->
                    Just (Just m)

                Route.Team ->
                    Just Nothing

                _ ->
                    Nothing

        ( team, teamCmd ) =
            case ( picked, model.team ) of
                ( Just p, Just kept ) ->
                    ( Just (Team.show p kept), Cmd.none )

                ( Just p, Nothing ) ->
                    Team.init model.config (isOwner model) p |> Tuple.mapBoth Just (Cmd.map TeamMsg)

                ( Nothing, _ ) ->
                    ( Nothing, Cmd.none )

        skill =
            case at of
                Route.Skill name ->
                    Just (Just name)

                Route.Skills ->
                    Just Nothing

                _ ->
                    Nothing

        ( skills, skillsCmd ) =
            case ( skill, model.skills ) of
                ( Just name, Just kept ) ->
                    Skills.show name kept |> Tuple.mapBoth Just (Cmd.map SkillsMsg)

                ( Just name, Nothing ) ->
                    Skills.init model.config name |> Tuple.mapBoth Just (Cmd.map SkillsMsg)

                ( Nothing, _ ) ->
                    ( Nothing, Cmd.none )
    in
    ( { model | settings = settings, team = team, skills = skills, composing = model.composing && settings == Nothing && team == Nothing && skills == Nothing }
    , Cmd.batch [ settingsCmd, teamCmd, skillsCmd ]
    )


isOwner : Model -> Bool
isOwner model =
    model.role == "owner"


initPlain : Config -> Route.Route -> ( Model, Cmd Msg )
initPlain config at =
    let
        selected =
            selectedOf at

        model =
            { config = config
            , selected = selected
            , listView = TL.Open
            , listMenu = Nothing
            , records = Dict.empty
            , releasesOpen = isReleases at
            , releasePick = pickOf at
            , team = Nothing
            , skills = Nothing
            , leaving = False
            , membersAsked = Nothing
            , settings = Nothing
            , moving = False
            , releases = Nothing
            , releasesOlder = []
            , releasesMore = Nothing
            , releasesLoadingOlder = False
            , releasesFailed = False
            , composing = False
            , listLoad = Loading
            , threadLoad =
                if selected == Nothing then
                    Ready

                else
                    Loading
            , role = Config.roleWord config.reader.role
            , since = Since.start
            , me = ""
            , shortcuts = []
            , threads = []
            , listMore = Nothing
            , listPaged = False
            , loadingMore = False
            , current = Nothing
            , atBottom = True
            , seen = Composer.unseen
            , drafts = Dict.empty
            , touched = Set.empty
            , asked = selected |> Maybe.map Set.singleton |> Maybe.withDefault Set.empty
            , left = Dict.empty
            , below = 0
            , arrived = Set.empty
            , draft = ""
            , attachments = []
            , pending = []
            , nextRef = 1
            , viewer = Nothing
            , viewerLoaded = Set.empty
            , viewerFailed = Set.empty
            , viewerStages = Viewer.noStages
            , viewerChosen = Nothing
            , answering = Nothing
            , renaming = Nothing
            , now = 0
            , zone = Time.utc
            , dragging = False
            , visible = True
            , unseen = False
            , joined = False
            , said = Nothing
            , notice = Nothing
            , context = Nothing
            , people = []
            , online = Online.start
            , reactionKinds = []
            , typing = []
            , typedAt = 0
            , reacting = Nothing
            , mentionAt = 0
            , mentionShut = False
            , refThreads = []
            , refAsked = False
            , refLinks = []
            , who = Nothing
            , card = Nothing
            , hover = PersonHover.init
            , docs = Nothing
            , chat = Q.init
            , formDrafts = Dict.empty
            , reviewDrafts = Dict.empty
            , reviewIds = Dict.empty
            , reviewTray = False
            , reviewNoting = Nothing
            , recordEdit = Nothing
            , archiveAsking = False
            , viewerMap = False
            , viewerFrom = Nothing
            , docsOpen = False
            , desk = Desk.init
            , at = at
            , deskCame = Nothing
            , pageSeen = True
            , finding = Nothing
            , docFinding = Nothing
            }
    in
    ( model
    , Cmd.batch
        [ W.fetchThreads config Nothing (GotListing (Since.now model.since))
        , workspaceUnstash (Desk.recentsKey config)
        , draftAsk model
        , Composer.unsentKey config 0 |> Maybe.map workspaceUnstash |> Maybe.withDefault Cmd.none
        , R.fetch config Nothing GotReleases
        , fetchOpen model
        , workspaceOpen { topic = config.topicPrefix, thread = Maybe.withDefault 0 selected }
        , Task.perform GotZone Time.here
        , Task.perform Tick Time.now
        ]
    )


fetchOpen : Model -> Cmd Msg
fetchOpen model =
    case model.selected of
        Just id ->
            W.fetchThread model.config id Nothing (GotThread (Since.now model.since))

        Nothing ->
            Cmd.none


{-| Another Workspace address while on the page: the list stays, the
thread changes (and its channel).
-}
open : Route.Route -> Model -> ( Model, Cmd Msg )
open at model =
    draftFollows Nothing model (openAt at model)


openAt : Route.Route -> Model -> ( Model, Cmd Msg )
openAt at model =
    case at of
        -- The Search Desk is drawn over the page, which stays as it is
        -- under it: the thread, its place, the words in its composer.
        Route.Search _ ->
            deskFor at model

        _ ->
            let
                ( undesked, deskCmd ) =
                    deskFor at model

                ( withPanel, panelCmd ) =
                    panelFor at undesked

                ( opened, cmd ) =
                    openPlain at withPanel

                ( withDocs, docsCmd ) =
                    docsFor at opened

                -- A thread opened from the Desk keeps its strip while it is
                -- the thread shown.
                ( found, findCmd ) =
                    if Maybe.map .thread withDocs.finding == selectedOf at && withDocs.finding /= Nothing then
                        if model.desk.on || model.at == at then
                            -- Back from the Desk drawn over it: the thread
                            -- is where the reader left it.
                            seek withDocs

                        else
                            -- Come to from another page: at its message again.
                            seek { withDocs | finding = withDocs.finding |> Maybe.map (\f -> { f | shown = Nothing }) }

                    else if withDocs.finding /= Nothing then
                        ( { withDocs | finding = Nothing }, unmark )

                    else
                        ( withDocs, Cmd.none )

                -- A doc or a skill opened from the Desk keeps its marks
                -- and its strip while it is the one read.
                ( docFound, docFindCmd ) =
                    case found.docFinding of
                        Just f ->
                            if Just at == pickRoute f.pick then
                                ( found, workspaceFind { root = pickRoot f.pick, words = f.words, message = Nothing, n = f.n, row = Nothing } )

                            else
                                ( { found | docFinding = Nothing }, workspaceFind { root = pickRoot f.pick, words = [], message = Nothing, n = 0, row = Nothing } )

                        Nothing ->
                            ( found, Cmd.none )
            in
            -- A file dragged over the last one is over no thread now, and a
            -- person's card is closed.
            ( { docFound | dragging = False, said = Nothing, card = Nothing, hover = PersonHover.init }, Cmd.batch [ cmd, panelCmd, docsCmd, deskCmd, findCmd, docFindCmd ] )


{-| The Search Desk is up while the address names it (`Route.Search`).
Under it the page is not looked at: what comes in the thread there is
counted, not read (`Workspace.Reading`), as behind another tab.
-}
deskFor : Route.Route -> Model -> ( Model, Cmd Msg )
deskFor at model =
    let
        came =
            Back.opened
                { before =
                    -- A page that began on the Desk has nothing under it.
                    if isSearch model.at then
                        Nothing

                    else
                        Just (pathTo model model.at)
                , wasDesk = model.desk.on
                , isDesk = isSearch at
                }
                model.deskCame

        placed =
            { model | at = at, deskCame = came }
    in
    case at of
        Route.Search query ->
            let
                ( desk, cmd, out ) =
                    Desk.arrive (deskContext model) query model.desk

                ( seen, seenCmd, _ ) =
                    looked model.pageSeen { placed | desk = desk }
            in
            ( seen
            , Cmd.batch
                [ Cmd.map DeskMsg cmd
                , seenCmd
                , case out of
                    Desk.Replace q ->
                        Task.perform (\_ -> DeskAddress q) (Task.succeed ())

                    _ ->
                        Cmd.none
                ]
            )

        _ ->
            if model.desk.on then
                let
                    ( left, leftCmd ) =
                        Desk.leave (deskContext model) model.desk

                    ( seen, seenCmd, _ ) =
                        looked model.pageSeen { placed | desk = left }
                in
                ( seen, Cmd.batch [ seenCmd, Cmd.map DeskMsg leftCmd ] )

            else
                ( placed, Cmd.none )


isSearch : Route.Route -> Bool
isSearch at =
    case at of
        Route.Search _ ->
            True

        _ ->
            False


deskContext : Model -> Desk.Context
deskContext model =
    { config = model.config, focus = workspaceFocus, find = workspaceFind, pane = workspaceDesk, keep = workspaceStash }


{-| The marks in the thread taken away.
-}
unmark : Cmd msg
unmark =
    workspaceFind { root = "av-log", words = [], message = Nothing, n = 0, row = Nothing }


{-| The thread opened from the Desk, brought to its message: marked and
in view once the message is here; while it is not, the page before is
read (as "Earlier" reads it) until it is, or there is none.
-}
seek : Model -> ( Model, Cmd Msg )
seek model =
    case ( model.finding, model.current ) of
        ( Just f, Just o ) ->
            if o.thread.id /= f.thread then
                ( model, Cmd.none )

            else
                let
                    here =
                        f.message |> Maybe.map (\m -> List.any (\x -> x.id == m) o.messages) |> Maybe.withDefault True

                    words =
                        f.matches |> Maybe.map .words |> Maybe.withDefault (f.q |> String.toLower |> String.words)

                    desk =
                        model.desk
                in
                if here then
                    if f.shown == f.message && f.shown /= Nothing then
                        -- In view already: the marks alone (older pages, or
                        -- the words as the server has them, came).
                        ( model, workspaceFind { root = "av-log", words = words, message = f.message, n = f.n, row = Nothing } )

                    else
                        ( { model | finding = Just { f | shown = f.message, n = desk.finds + 1 }, desk = { desk | finds = desk.finds + 1 } }
                        , workspaceFind { root = "av-log", words = words, message = f.message, n = desk.finds + 1, row = Nothing }
                        )

                else if o.more && o.older == Nothing then
                    let
                        ( next, cmd, _ ) =
                            update LoadOlder model
                    in
                    ( next, cmd )

                else
                    ( model, Cmd.none )

        _ ->
            ( model, Cmd.none )


sought : ( Model, Cmd Msg, Out ) -> ( Model, Cmd Msg, Out )
sought ( model, cmd, out ) =
    let
        ( next, more ) =
            seek model
    in
    ( next, Cmd.batch [ cmd, more ], out )


isReleases : Route.Route -> Bool
isReleases at =
    case at of
        Route.Releases ->
            True

        Route.Release _ ->
            True

        _ ->
            False


{-| The release an address picks (`<base>/releases?v=<version>`).
-}
pickOf : Route.Route -> Maybe String
pickOf at =
    case at of
        Route.Release v ->
            Just v

        _ ->
            Nothing


openPlain : Route.Route -> Model -> ( Model, Cmd Msg )
openPlain at model =
    let
        selected =
            selectedOf at

        releasesOpen =
            isReleases at
    in
    if selected == model.selected && releasesOpen == model.releasesOpen then
        ( { model | releasePick = pickOf at }, Cmd.none )

    else if selected == model.selected then
        -- Between the two tabs: to Releases leaves a new thread unsent; to
        -- the Inbox keeps one the plus just opened (`NewThread`).
        ( { model | releasesOpen = releasesOpen, releasePick = pickOf at, composing = model.composing && not releasesOpen }, Cmd.none )

    else
        let
            next =
                { model
                    | selected = selected
                    , releasesOpen = releasesOpen
                    , releasePick = pickOf at
                    , composing = model.composing && selected == Nothing && not releasesOpen
                    , current = Nothing
                    , threadLoad =
                        if selected == Nothing then
                            Ready

                        else
                            Loading
                    , atBottom = True
                    , below = 0
                    , unseen = False
                    , arrived = Set.empty
                    , renaming = Nothing
                    , viewer = Nothing
                    , reviewTray = False
                    , reviewNoting = Nothing
                    , recordEdit = Nothing
                    , archiveAsking = False
                    , viewerFrom = Nothing
                    , typing = []
                    , reacting = Nothing
                    , who = Nothing

                    -- a message on its way stays so: it is answered
                    -- wherever the reader is by then (`pendingHere`)
                    , pending = model.pending

                    -- a camera's new thread left for another one is thrown
                    -- away, its picture with it
                    , context =
                        if selected == Nothing then
                            model.context

                        else
                            Nothing
                    , attachments =
                        if selected /= Nothing && model.context /= Nothing then
                            []

                        else
                            model.attachments
                }
        in
        ( next
        , Cmd.batch
            [ fetchOpen next
            , workspaceOpen { topic = model.config.topicPrefix, thread = Maybe.withDefault 0 selected }

            -- Gone with the thread: its history entry is left as it is
            -- (going back over it would undo this move).
            , if model.viewer /= Nothing then
                workspaceViewer "forget"

              else
                Cmd.none
            ]
        )


{-| The bar's camera's screenshot (`Workspace.Camera`): the
new thread's composer open, the screenshot attached as a picked file is
(the same checks, the same upload when it is sent), the line saying where
the camera was tapped over it, and the caret in the box.
-}
compose : WorkspaceCamera.Shot -> Model -> ( Model, Cmd Msg )
compose shot model =
    let
        ( attached, cmd, _ ) =
            attach [ shot.file ]
                { model | composing = True, releasesOpen = False, attachments = [], notice = Nothing, context = Just shot.context }
    in
    draftFollows Nothing model ( attached, Cmd.batch [ cmd, workspaceFocus "av-input" ] )


draftTyped : String -> Model -> ( Model, Cmd Msg, Out )
draftTyped text model =
    let
        askRefs =
            not model.refAsked && Text.refQuery text /= Nothing
    in
    ( { model | draft = text, mentionAt = 0, mentionShut = False, refAsked = model.refAsked || askRefs }
    , Cmd.batch
        [ if model.selected /= Nothing && String.trim text /= "" then
            Task.perform TypedAt Time.now

          else
            Cmd.none

        -- The `#` picker's threads: the list's read, open and
        -- archived together, once.
        , if askRefs then
            Cmd.batch
                [ W.fetchAll model.config Nothing GotRefThreads
                , if Sections.isShown model.config.sections Sections.Docs then
                    fetchRefLinks model.config

                  else
                    Cmd.none
                ]

          else
            Cmd.none
        ]
    , NoOut
    )


{-| Where words are being written, if anywhere: the open thread, or the
new thread's box.
-}
draftPlace : Model -> Maybe Composer.Place
draftPlace model =
    Composer.place { selected = model.selected, composing = model.composing }


draftKey : Model -> Maybe String
draftKey model =
    draftPlace model |> Maybe.andThen (Composer.placeId >> Composer.draftKey model.config)


{-| The words kept on this device for the place now open, asked back
(`workspace.js` answers with a "stash").
-}
draftAsk : Model -> Cmd Msg
draftAsk model =
    draftKey model |> Maybe.map workspaceUnstash |> Maybe.withDefault Cmd.none


{-| The messages on their way, or failed, of the thread shown (of the
new thread's box, when that is).
-}
pendingHere : Model -> List Pending
pendingHere model =
    List.filter (\p -> p.thread == model.selected) model.pending


{-| The words in a place's box: the box itself for the place shown, the
copy in the page's memory for any other.
-}
boxAt : Int -> Model -> String
boxAt at model =
    if Maybe.map Composer.placeId (draftPlace model) == Just at then
        model.draft

    else
        Dict.get at model.drafts |> Maybe.withDefault ""


boxPut : Int -> String -> Model -> Model
boxPut at words model =
    if Maybe.map Composer.placeId (draftPlace model) == Just at then
        { model | draft = words }

    else if Composer.keep words == "" then
        { model | drafts = Dict.remove at model.drafts }

    else
        { model | drafts = Dict.insert at words model.drafts }


{-| The person's own hand on a place's box (a key in it, or its send):
from here on the box is theirs, so it follows nothing heard from another
tab, its words are written to the device, and the unanswered words put
back in it at the load are its words now.
-}
own : Int -> Model -> Model
own at model =
    { model | touched = Set.insert at model.touched, left = Dict.remove at model.left }


{-| What the device keeps of the boxes: the words of each place whose box
this tab's person has had a hand in, and of no other.
-}
draftsKept : Model -> Dict.Dict Int String
draftsKept model =
    Set.toList model.touched
        |> List.map (\at -> ( at, Composer.keep (boxAt at model) ))
        |> Dict.fromList


{-| What the device keeps of the unanswered messages of each place: the
words put back at the load that are still in an untouched box, then the
words of the messages on their way or failed.
-}
unsentKept : Model -> Dict.Dict Int String
unsentKept model =
    List.foldl
        (\p all -> Dict.update (Maybe.withDefault 0 p.thread) (\was -> Just (Maybe.withDefault [] was ++ [ { ref = p.ref, words = p.text } ])) all)
        model.left
        model.pending
        |> Dict.map (\_ words -> Composer.encodeUnsent words)
        |> Dict.filter (\_ words -> words /= "")


{-| Whether a thread holds a message of the reader's that was not sent: a
failed one of this page, or unanswered words put back at the load.
-}
notSent : Model -> Int -> Bool
notSent model thread =
    notSentWords model thread /= Nothing


{-| The words of the first such message.
-}
notSentWords : Model -> Int -> Maybe String
notSentWords model thread =
    (List.filter (\p -> p.failed && p.thread == Just thread) model.pending |> List.map .text)
        ++ (Dict.get thread model.left |> Maybe.withDefault [] |> List.map .words)
        |> List.head


{-| When a thread's log is read: unanswered words put back at the load
that the thread already holds (a message of the reader's with the same
words in the last two minutes: the send was taken, only its answer was
lost) are forgotten, so one tap cannot send them twice.
-}
forgetSent : W.ThreadPage -> Model -> Model
forgetSent read model =
    let
        at =
            read.thread.id

        was =
            Dict.get at model.left |> Maybe.withDefault []

        mine =
            read.messages
                |> List.filter
                    (\m ->
                        (m.at >= model.now - 120000)
                            && (case m.author of
                                    Person p ->
                                        p.id == read.me

                                    Agent _ ->
                                        False
                               )
                    )
                |> List.map (.body >> String.trim)

        now =
            Composer.unanswered { unsent = was, mine = mine }
    in
    if was == [] || List.length now == List.length was then
        model

    else
        boxPut at
            (Composer.rebox { box = boxAt at model, was = List.map .words was, now = List.map .words now })
            { model
                | left =
                    if now == [] then
                        Dict.remove at model.left

                    else
                        Dict.insert at now model.left
            }


{-| After every step of the page (docs/client.md, "A draft for each
thread"): when the place shown changes, the words in the box are put by
under the place they were written in and the box takes the new place's
own (asked back from the device the first time the place is opened);
then whatever the device should now keep that it does not is written.
A step that only hears the device (`heard`: what it kept, or what another
tab changed) writes nothing, ever: a tab writes a place's words only when
its own person types in that place's box, sends or discards.
-}
draftFollows : Maybe (List { key : String, value : String }) -> Model -> ( Model, Cmd Msg ) -> ( Model, Cmd Msg )
draftFollows heard before ( after, cmd ) =
    let
        now =
            follow heard before after
    in
    if not now.moved && now.writes == [] then
        ( after, cmd )

    else
        ( now.model
        , Cmd.batch
            (cmd
                :: (if now.asks then
                        draftAsk now.model

                    else
                        Cmd.none
                   )
                :: List.map workspaceStash now.writes
            )
        )


{-| The pure part of `draftFollows`: the page with its box on the place
now shown, whether that place's kept words are to be asked for (its first
opening), and what is to be written to the device.
-}
follow : Maybe (List { key : String, value : String }) -> Model -> Model -> { model : Model, moved : Bool, asks : Bool, writes : List { key : String, value : String } }
follow heard before after =
    let
        from =
            draftPlace before

        to =
            draftPlace after

        placed =
            if from == to then
                after

            else
                let
                    now =
                        Composer.switch { from = from, to = to, box = after.draft, drafts = after.drafts }
                in
                { after | draft = now.box, drafts = now.drafts, mentionAt = 0, mentionShut = False }

        fresh =
            if from == to then
                Nothing

            else
                to
                    |> Maybe.map Composer.placeId
                    |> Maybe.andThen
                        (\at ->
                            if Set.member at placed.asked then
                                Nothing

                            else
                                Just at
                        )

        under key ( at, words ) =
            key placed.config at |> Maybe.map (\k -> { key = k, value = words })
    in
    { model =
        case fresh of
            Just at ->
                { placed | asked = Set.insert at placed.asked }

            Nothing ->
                placed
    , moved = from /= to
    , asks = fresh /= Nothing
    , writes =
        case heard of
            Just few ->
                few

            Nothing ->
                List.filterMap (under Composer.draftKey) (Composer.writes (draftsKept before) (draftsKept placed))
                    ++ List.filterMap (under Composer.unsentKey) (Composer.writes (unsentKept before) (unsentKept placed))
    }


{-| What a step of the page writes to the device (for the tests: the same
rule `update` runs).
-}
written : Msg -> Model -> List { key : String, value : String }
written msg model =
    let
        ( stepped, _, _ ) =
            updatePage msg model
    in
    (follow (hears msg model) model (settle msg stepped)).writes


settle : Msg -> Model -> Model
settle msg stepped =
    case msg of
        GotThread _ (Ok read) ->
            forgetSent read stepped

        _ ->
            stepped


{-| Whether a step only hears the device (what it kept, asked back, or
what another tab of this browser changed), and the little such a step
may write to it. Nothing, but for two things, neither of which can be
answered by another tab with a write that is answered again:

  - a place's kept words went away in another tab while this tab's box,
    typed in, holds words: they are written back, once
    (`Composer.rewrites`);
  - a message with exactly this box's words was sent from another tab:
    the box empties (`sentThere`), and a box that was typed in has its
    kept words forgotten.

-}
hears : Msg -> Model -> Maybe (List { key : String, value : String })
hears msg model =
    case msg of
        Incoming value ->
            case D.decodeValue (D.map2 Tuple.pair (D.field "type" D.string) (D.field "payload" D.value)) value of
                Ok ( "stash", _ ) ->
                    Just []

                Ok ( "stash_changed", payload ) ->
                    case D.decodeValue (D.map2 Tuple.pair (D.field "key" D.string) (D.field "value" (D.nullable D.string))) payload of
                        Ok ( key, new ) ->
                            case ( Composer.placeOf model.config key, sentAt key (D.decodeValue (D.field "old" (D.nullable D.string)) payload |> Result.withDefault Nothing) new model ) of
                                ( Just at, _ ) ->
                                    if Composer.rewrites { touched = Set.member at model.touched, box = boxAt at model, new = new } then
                                        Composer.draftKey model.config at |> Maybe.map (\k -> [ { key = k, value = boxAt at model } ]) |> Maybe.withDefault [] |> Just

                                    else
                                        Just []

                                ( Nothing, Just at ) ->
                                    if Set.member at model.touched then
                                        Composer.draftKey model.config at |> Maybe.map (\k -> [ { key = k, value = "" } ]) |> Maybe.withDefault [] |> Just

                                    else
                                        Just []

                                _ ->
                                    Just []

                        Err _ ->
                            Just []

                _ ->
                    Nothing

        _ ->
            Nothing


{-| The place whose box holds exactly the words of a message just sent
from another tab: the list of unanswered messages changed there, and an
entry new to it that is not this tab's has the box's words.
-}
sentAt : String -> Maybe String -> Maybe String -> Model -> Maybe Int
sentAt key old new model =
    Composer.unsentPlace model.config key
        |> Maybe.andThen
            (\at ->
                if
                    Composer.sentElsewhere
                        { box = boxAt at model
                        , entries = Composer.decodeUnsent new

                        -- (only a message that just went: not one that was already waiting)
                        , own = List.map .ref model.pending ++ List.map .ref (Composer.decodeUnsent old)
                        }
                        && not (Dict.member at model.left)
                then
                    Just at

                else
                    Nothing
            )


{-| That box emptied, so one more tap cannot send the words twice.
-}
sentThere : D.Value -> Model -> Model
sentThere value model =
    case D.decodeValue (D.map2 Tuple.pair (D.field "type" D.string) (D.field "payload" (D.map2 Tuple.pair (D.field "key" D.string) (D.field "value" (D.nullable D.string))))) value of
        Ok ( "stash_changed", ( key, new ) ) ->
            case sentAt key (D.decodeValue (D.at [ "payload", "old" ] (D.nullable D.string)) value |> Result.withDefault Nothing) new model of
                Just at ->
                    boxPut at "" model

                Nothing ->
                    model

        _ ->
            model


{-| Leaving the page: the socket goes, and the viewer's history entry is
forgotten (left where it is: going back over it would undo the move), so
the next opening pushes one of its own.
-}
leave : Cmd msg
leave =
    Cmd.batch [ workspaceClose (), workspaceViewer "forget", workspaceGuard False ]


{-| The live version, as the releases say it (the top bar's Releases entry
shows it).
-}
liveVersion : Model -> Maybe String
liveVersion model =
    model.releases |> Maybe.andThen (.live >> .version)


withConfig : Config -> Model -> Model
withConfig config model =
    { model | config = { config | visit = model.config.visit } }


{-| Which tab is up: Releases only while nothing of the Inbox's is open
(a thread, the new thread's composer). Every way into a thread or the
composer therefore selects the Inbox, whatever the address said before.
-}
onReleases : Model -> Bool
onReleases model =
    model.releasesOpen && model.selected == Nothing && not model.composing


{-| "My agent" fills the pane: the reader's own agent, its choice, its
token once.
-}
onAgent : Model -> Bool
onAgent model =
    model.settings /= Nothing && model.selected == Nothing && not model.composing


{-| Team is up: its rail and the member picked.
-}
onTeam : Model -> Bool
onTeam model =
    model.team /= Nothing && model.selected == Nothing && not model.composing


{-| Skills is up: its rail and the skill picked.
-}
onSkills : Model -> Bool
onSkills model =
    model.skills /= Nothing && model.selected == Nothing && not model.composing


{-| The Docs pane fills the pane while its address is open.
-}
onDocs : Model -> Bool
onDocs model =
    model.docsOpen && model.docs /= Nothing && model.selected == Nothing && not model.composing


{-| On a phone the detail (an item picked) replaces the list: a thread
open or being started, a release picked, a doc, its history, its editor
or a tag, "My agent".
-}
detailOpen : Model -> Bool
detailOpen model =
    model.selected
        /= Nothing
        || model.composing
        || onAgent model
        || (onTeam model && (model.team |> Maybe.andThen .picked) /= Nothing)
        || (onSkills model && (model.skills |> Maybe.map Skills.detailOpen) == Just True)
        || (onReleases model && model.releasePick /= Nothing)
        || (onDocs model && (model.docs |> Maybe.map Docs.detailOpen) == Just True)



-- UPDATE


type
    Msg
    -- Each read with its number from when it was sent (`Workspace.Since`).
    = GotListing Int (Result Api.Error W.Listing)
    | GotMoreThreads Int TL.View (Result Api.Error W.Listing)
    | MoreThreads
    | GotThread Int (Result Api.Error W.ThreadPage)
    | GotOlder Int (Result Api.Error W.ThreadPage)
    | GotAgain Int Int (Result Api.Error W.ThreadPage)
    | GotCard Int Int (Result Api.Error W.ThreadPage)
    | Incoming D.Value
    | DeskMsg Desk.Msg
    | DeskAddress String
    | FindStep Int
    | FindNext
    | FindClose
    | GotFindMatches Int (Result Api.Error SApi.Matches)
      -- The results of the search a strip read from the address is of.
    | GotFindResults String (Result Api.Error SApi.Answer)
    | Tick Time.Posix
    | GotZone Time.Zone
    | DraftChanged (Maybe Composer.Place) String
    | Composed Bool
    | Pressed String
    | PressedShortcut Shortcut
    | Pick
    | Picked File (List File)
    | Previewed File String
    | Unattach Int
    | DropContext
    | DragOver Bool
    | Sent String (Result Api.Error { message : Message, thread : Thread })
    | Retry String
    | Resend String
    | Discard String
    | Answer Int Bool
    | Answered Int (Result Api.Error Message)
    | ArchiveAsked (Result Api.Error Message)
    | ArchiveTap Int W.ArchiveCard Archive.Tap
    | ArchiveTapped Int (Result Api.Error { message : Maybe Message, answer : Message })
    | RecordEdit
    | RecordEditCancel
    | RecordSummary String
    | RecordQuestions String
    | RecordSave
    | RecordSaved Int (Result Api.Error W.Record)
    | OpenImage Int
    | CloseImage
    | ViewerStep Int (Maybe String)
    | ViewerMove Int Int (Maybe String)
    | ViewerJump Int
    | ViewerMap Bool
    | ViewerLoaded Int
    | ViewerFailed Int
    | ViewerFocus String
    | Jump
    | LoadOlder
      -- A fold of an agent's searches, opened or closed (by its first search).
    | SearchFold Int
      -- An arrow in an open fold: the row to focus.
    | SearchStep Int
    | Back
    | NewThread
    | StartRename
    | RenameChanged String
    | SaveRename
    | CancelRename
    | Renamed (Result Api.Error Thread)
    | Archive
    | Archived (Result Api.Error ())
    | Marked (Result Api.Error ())
    | GotAll Int (Result Api.Error W.Listing)
    | GotArchived Int (Result Api.Error W.Listing)
    | OpenListMenu
    | CloseListMenu Bool
    | ListMenuKey Key
    | ListButtonKey Key
    | PickListView TL.View
    | InboxTab
    | Unarchive
    | Unarchived (Result Api.Error Thread)
    | GotReleases (Result Api.Error R.Page)
    | PickRelease String
    | ReleaseBack
    | TeamMsg Team.Msg
    | SkillsMsg Skills.Msg
    | SettingsMsg Settings.Msg
    | Move String
    | Moved (Result Api.Error { message : Message, thread : Thread })
    | OlderReleases
    | RetryReleases
    | GotOlderReleases (Result Api.Error R.Page)
    | Escape
    | CardMsg PersonCard.Msg
    | HoverDue Int
    | Ignored
    | TypedAt Time.Posix
    | TypingSeen W.Typing Time.Posix
    | TypingTick Time.Posix
    | OpenReactions Int
    | CloseReactions
    | React Int String
    | Reacted (Result Api.Error W.Reactions)
    | Mention W.Someone
    | TogglePin Int Bool
    | PinSaid Bool (Result Api.Error ())
    | CloseSaid
    | Refer Thread
    | GotRefThreads (Result Api.Error W.Listing)
    | GotRefLinks (Result Api.Error (List ( String, String, String )))
    | ReferLink ( String, String, String )
    | MentionMove Int
    | MentionShut
    | Ignore
    | DocsMsg Docs.Msg
    | Looked Browser.Events.Visibility
    | ChatMsg Q.Msg
    | FormMsg Int Int Form.Msg
    | FormSent Int (Result Api.Error Message)
      -- A review of a mock grid (`Workspace.Review`), by the grid's message.
    | ReviewMsg Int Review.Msg
    | ReviewTray Bool
    | ReviewNoting Bool
    | ReviewNoteLeft
    | ReviewNoteDone
    | ReviewNoteCancel
    | ReviewGo Int
    | ReviewOpen Int Bool
    | ReviewItem String Int
    | ReviewSent Int (Result Api.Error Message)
    | ViewerKey Review.Key
    | ViewerStaged Bool Viewer.Stage
    | ViewerMode Viewer.Mode (Maybe String)
    | ViewerToggleMode String
    | ViewerScroll Viewer.Scroll
    | ViewerScrolled


{-| What the page of `from` asked for or heard, come here. This page's own
is an `update`. Another's (the reader went on to another workspace, or left
and came back, before it was answered) is dropped: it is nothing of this
page's. Only something they asked to be changed and that was not is said.
-}
receive : Config.From -> Msg -> Model -> ( Model, Cmd Msg, Out )
receive from msg model =
    if from.visit == model.config.visit then
        update msg model

    else
        case lost msg of
            Just said ->
                ( { model | said = Just ("In " ++ from.slug ++ ", " ++ said) }, Cmd.none, NoOut )

            Nothing ->
                ( model, Cmd.none, NoOut )


{-| What was done in a workspace the reader has gone on from, for the shell's
list of them: they left it, or its logo changed.
-}
behind : Msg -> Out
behind msg =
    case msg of
        TeamMsg (Team.LeftIt (Ok ())) ->
            Gone

        SettingsMsg (Settings.LogoMsg (Logo.Changed (Ok now))) ->
            LogoChanged now.logo

        _ ->
            NoOut


{-| Every change, then one rule for the viewer: an open image the thread
no longer holds (a refetch that kept only the newest page, a thread
moved on) closes it, its history entry with it, so the viewer is never
open without being on screen. The simpler of the two correct answers
(rather than a snapshot of the images kept while it is open): what the
reader sees is always the thread's. And one for its modes: a mode chosen
(Fit or Full width) is the open image's alone, so it goes when the
viewer moves to another image, and the stages' sizes go when it closes
(a window may be another size by the next opening).
-}
update : Msg -> Model -> ( Model, Cmd Msg, Out )
update msg model =
    let
        ( stepped, stepCmd, out ) =
            updatePage msg model

        ( moved, cmd ) =
            draftFollows (hears msg model) model ( settle msg stepped, stepCmd )

        next =
            if moved.viewer == model.viewer then
                moved

            else
                { moved | viewerChosen = Nothing }
    in
    case next.viewer of
        Just imageId ->
            if Viewer.indexOf imageId (shownImages next) == Nothing then
                ( { next | viewer = Nothing, reviewTray = False, reviewNoting = Nothing, viewerMap = False, viewerFrom = Nothing, viewerStages = Viewer.noStages }, Cmd.batch [ cmd, workspaceViewer "close" ], out )

            else
                ( next, cmd, out )

        Nothing ->
            if next.viewerStages == Viewer.noStages then
                ( next, cmd, out )

            else
                ( { next | viewerStages = Viewer.noStages }, cmd, out )


updatePage : Msg -> Model -> ( Model, Cmd Msg, Out )
updatePage msg model =
    case msg of
        GotListing at (Ok listing) ->
            if model.leaving then
                -- The lobby closed and came back: still in here.
                update (GotListing at (Ok listing)) { model | leaving = False }

            else if model.listView /= TL.Open then
                -- Asked before the view was picked: the open list alone is not shown.
                ( model, Cmd.none, NoOut )

            else
                landList at listing model

        GotListing at (Err err) ->
            listRefused at err model

        GotAll at (Ok listing) ->
            if model.listView == TL.All then
                landList at listing model

            else
                ( model, Cmd.none, NoOut )

        GotAll at (Err err) ->
            listRefused at err model

        GotArchived at (Ok listing) ->
            if model.listView == TL.Archived then
                landList at listing model

            else
                ( model, Cmd.none, NoOut )

        GotArchived at (Err err) ->
            listRefused at err model

        -- The Inbox tab: always the page as a fresh landing shows it (the
        -- link itself goes to /workspace): a new thread left unsent is
        -- thrown away, as Back does.
        InboxTab ->
            ( leaveComposer model, Cmd.none, NoOut )

        OpenListMenu ->
            if model.listMenu == Nothing then
                ( { model | listMenu = Just model.listView }, workspaceFocus (TL.rowId model.listView), NoOut )

            else
                update (CloseListMenu True) model

        CloseListMenu back ->
            ( { model | listMenu = Nothing }
            , if back then
                workspaceFocus TL.buttonId

              else
                Cmd.none
            , NoOut
            )

        ListMenuKey pressed ->
            case model.listMenu of
                Just at ->
                    case TL.key pressed at of
                        TL.Focus row ->
                            ( { model | listMenu = Just row }, workspaceFocus (TL.rowId row), NoOut )

                        TL.Pick row ->
                            update (PickListView row) model

                        TL.Close ->
                            update (CloseListMenu True) model

                        TL.Naught ->
                            ( model, Cmd.none, NoOut )

                Nothing ->
                    ( model, Cmd.none, NoOut )

        ListButtonKey pressed ->
            -- A key on the menu's button (`DocsMenus.onButtonKey`): an
            -- arrow opens it, and a key pressed once it is open, before
            -- the focus is in it, does what it would there.
            if model.listMenu /= Nothing then
                update (ListMenuKey pressed) model

            else if DocsMenus.opens pressed then
                update OpenListMenu model

            else
                ( model, Cmd.none, NoOut )

        PickListView picked ->
            let
                closed =
                    { model | listMenu = Nothing }
            in
            if picked == model.listView then
                ( closed, workspaceFocus TL.buttonId, NoOut )

            else
                relist
                    { closed
                        | listView = picked
                        , listLoad = Loading
                        , threads = []
                        , listMore = Nothing
                        , listPaged = False
                        , loadingMore = False
                    }
                    |> (\( next, cmd, out ) -> ( next, Cmd.batch [ cmd, workspaceFocus TL.buttonId ], out ))

        MoreThreads ->
            case ( model.listMore, model.loadingMore ) of
                ( Just cursor, False ) ->
                    ( { model | loadingMore = True }
                    , (case model.listView of
                        TL.All ->
                            W.fetchAll

                        TL.Archived ->
                            W.fetchArchived

                        TL.Open ->
                            W.fetchThreads
                      )
                        model.config
                        (Just cursor)
                        (GotMoreThreads (Since.now model.since) model.listView)
                    , NoOut
                    )

                _ ->
                    ( model, Cmd.none, NoOut )

        GotMoreThreads at asked (Ok listing) ->
            -- A page asked for another list (before a view was picked) is
            -- not this list's.
            if asked /= model.listView || not model.loadingMore then
                ( model, Cmd.none, NoOut )

            else
                ( { model
                    | threads = model.threads ++ List.filter (\t -> not (List.any (\o -> o.id == t.id) model.threads)) (Since.rows { at = at, keep = TL.keeps asked, whole = listing.more == Nothing } model.since [] listing.threads)
                    , records = Dict.union (Dict.fromList listing.records) model.records
                    , listMore = listing.more
                    , since = Since.have listing.threads model.since
                    , listPaged = True
                    , loadingMore = False
                  }
                , Cmd.none
                , NoOut
                )

        GotMoreThreads _ asked (Err _) ->
            if asked == model.listView then
                ( { model | loadingMore = False }, Cmd.none, NoOut )

            else
                ( model, Cmd.none, NoOut )

        GotThread at (Ok read) ->
            case ( Just read.thread.id == model.selected, Since.page at model.since ) of
                ( True, Just since ) ->
                    let
                        held =
                            model.current
                                |> Maybe.andThen
                                    (\o ->
                                        if o.thread.id == read.thread.id then
                                            Just o

                                        else
                                            Nothing
                                    )

                        -- What was heard since it was asked is newer.
                        page =
                            case held of
                                Just o ->
                                    { read
                                        | thread = Since.thread at since (Just o.thread) read.thread
                                        , messages = Since.messages at since o.messages read.messages
                                    }

                                Nothing ->
                                    read

                        -- Where something came meanwhile the pane stays, if
                        -- what it showed is still here.
                        new =
                            held |> Maybe.andThen (\o -> Reading.missed (isNews model.me) o.sure o.messages page.messages)

                        current =
                            case held of
                                Just o ->
                                    let
                                        older =
                                            Reading.keeps new model
                                    in
                                    { thread = page.thread
                                    , messages = Reading.join older o.messages page.messages
                                    , more =
                                        if older then
                                            o.more

                                        else
                                            page.more
                                    , older =
                                        if older then
                                            o.older

                                        else
                                            Nothing
                                    , again = Nothing
                                    , sure = Nothing
                                    , docEvents =
                                        if older then
                                            withOlder page.docEvents o.docEvents

                                        else
                                            -- One heard since the read was sent is kept.
                                            SearchLines.readAgain (List.map .id page.messages |> List.maximum |> Maybe.withDefault 0) page.docEvents o.docEvents
                                    , searches =
                                        if older then
                                            withOlder page.searchEvents o.searches

                                        else
                                            -- One heard since the read was sent is kept.
                                            SearchLines.readAgain (List.map .id page.messages |> List.maximum |> Maybe.withDefault 0) page.searchEvents o.searches
                                    , unfolded = o.unfolded

                                    -- One heard since the read was sent is newer.
                                    , record =
                                        if Since.newer at (Since.Recorded page.thread.id) since then
                                            o.record

                                        else
                                            page.record
                                    }

                                Nothing ->
                                    { thread = page.thread, messages = page.messages, more = page.more, older = Nothing, again = Nothing, sure = Nothing, docEvents = page.docEvents, searches = page.searchEvents, unfolded = Set.empty, record = page.record }

                        landed =
                            { model
                                | threadLoad = Ready
                                , since = since
                                , role = roleOf at page.role model
                                , me = page.me
                                , shortcuts = page.shortcuts
                                , people = Since.people at since page.people
                                , reactionKinds = page.reactionKinds
                                , current = Just current
                                , threads =
                                    List.map
                                        (\t ->
                                            if t.id == page.thread.id then
                                                { t
                                                    | status =
                                                        if Since.newer at (Since.Status t.id) since then
                                                            t.status

                                                        else
                                                            page.thread.status
                                                }

                                            else
                                                t
                                        )
                                        model.threads
                            }

                        -- Heard of before there was a thread here to keep
                        -- it on: read once more.
                        overtaken =
                            held
                                == Nothing
                                && (Since.missed at since page.thread.id
                                        || Since.newer at (Since.Written page.thread.id) since
                                        || Since.newer at (Since.Archived page.thread.id) since
                                        || List.any (\m -> Since.newer at (Since.Words m.id) since) page.messages
                                   )

                        next =
                            if overtaken then
                                { landed | since = Since.ask landed.since }

                            else
                                landed

                        -- An archived thread with a record opens on it, at
                        -- the top, as a doc opens on its head.
                        -- Opened at a message a search found: what is
                        -- unread stays so, counted under the pane, until
                        -- its end is reached.
                        what =
                            if held == Nothing && Maybe.map .thread next.finding == Just page.thread.id && page.thread.unread > 0 then
                                Reading.Sought page.thread.unread

                            else
                                Reading.Landed new

                        ( seen, seeing ) =
                            readingAt (Archive.opensAt { first = held == Nothing, archived = page.thread.archived, record = page.record }) what next

                        ( asked, again ) =
                            readAgain (List.head page.messages |> Maybe.map .id |> Maybe.withDefault 0) seen
                    in
                    ( asked
                    , Cmd.batch
                        (seeing
                            :: again
                            :: (if overtaken then
                                    refetch next

                                else
                                    Cmd.none
                               )
                            -- Each open form's draft, if this browser kept one,
                            -- under the account as the page now knows it (on a
                            -- cold load the people's list may not have answered).
                            :: List.map workspaceUnstash (draftKeys landed page.messages)
                        )
                    , NoOut
                    )
                        |> sought

                _ ->
                    ( model, Cmd.none, NoOut )

        GotThread _ (Err err) ->
            refused err { model | threadLoad = Failed }

        GotOlder at (Ok page) ->
            case model.current |> Maybe.andThen (waitedFor .older at) of
                Just o ->
                    let
                        next =
                            { model | current = Just { o | messages = page.messages ++ o.messages, more = page.more, older = Nothing, docEvents = page.docEvents ++ List.filter (\e -> not (List.any (\n -> n.id == e.id) page.docEvents)) o.docEvents, searches = page.searchEvents ++ List.filter (\e -> not (List.any (\n -> n.id == e.id) page.searchEvents)) o.searches } }

                        -- Asked before a drop, or before one of them changed:
                        -- they were not here to change, so read once more (a
                        -- reading on its way comes to them by itself).
                        ( asked, again ) =
                            if o.again == Nothing && (at < model.since.threads || List.any (\m -> Since.newer at (Since.Words m.id) model.since) page.messages) then
                                readAgain (List.head o.messages |> Maybe.map .id |> Maybe.withDefault 0) next

                            else
                                ( next, Cmd.none )
                    in
                    ( asked
                    , Cmd.batch (workspaceScroll "release" :: again :: List.map workspaceUnstash (draftKeys model page.messages))
                    , NoOut
                    )
                        |> sought

                Nothing ->
                    ( model, Cmd.none, NoOut )

        GotOlder at (Err _) ->
            case model.current |> Maybe.andThen (waitedFor .older at) of
                Just o ->
                    ( { model | current = Just { o | older = Nothing } }, Cmd.none, NoOut )

                Nothing ->
                    ( model, Cmd.none, NoOut )

        GotAgain at before (Ok page) ->
            case model.current |> Maybe.andThen (waitedFor .again at) of
                Just o ->
                    let
                        messages =
                            Reading.again { before = before, more = page.more } o.messages (Since.messages at model.since o.messages page.messages)

                        ( next, cmd ) =
                            readAgain
                                (if page.more then
                                    List.head page.messages |> Maybe.map .id |> Maybe.withDefault 0

                                 else
                                    0
                                )
                                { model | current = Just { o | messages = messages } }
                    in
                    ( next
                    , Cmd.batch
                        [ if messages == o.messages then
                            Cmd.none

                          else
                            workspaceScroll "keep"
                        , cmd
                        ]
                    , NoOut
                    )

                Nothing ->
                    ( model, Cmd.none, NoOut )

        GotAgain at _ (Err _) ->
            case model.current |> Maybe.andThen (waitedFor .again at) of
                Just o ->
                    ( { model | current = Just { o | again = Nothing } }, Cmd.none, NoOut )

                Nothing ->
                    ( model, Cmd.none, NoOut )

        GotCard at id (Ok page) ->
            let
                next =
                    { model | answering = Nothing, role = roleOf at page.role model }

                here =
                    Maybe.map (.thread >> .id) model.current == Just page.thread.id
            in
            -- Read again whole since, or changed: what is here is newer.
            if not here || at < model.since.threads || Since.newer at (Since.Words id) model.since then
                ( next, Cmd.none, NoOut )

            else
                case List.filter (\m -> m.id == id) page.messages of
                    card :: _ ->
                        ( replaceMessage card next, workspaceScroll "keep", NoOut )

                    [] ->
                        ( { next | current = Maybe.map (\o -> { o | messages = List.filter (\m -> m.id /= id) o.messages }) next.current }, workspaceScroll "keep", NoOut )

        GotCard _ _ (Err err) ->
            refused err { model | answering = Nothing }

        Incoming value ->
            incoming value (sentThere value model)

        Tick posix ->
            ( { model | now = Time.posixToMillis posix }, Cmd.none, NoOut )

        GotZone zone ->
            ( { model | zone = zone }, Cmd.none, NoOut )

        -- The words, with the place their box was drawn for. A key that
        -- arrives after the thread changed and before the box is drawn
        -- again carries the old thread's words: they are put by under
        -- their own thread, and this thread's box is left as it is.
        DraftChanged for text ->
            if for /= draftPlace model then
                let
                    filed =
                        Composer.typed { open = draftPlace model, for = for, words = text, box = model.draft, drafts = model.drafts }
                in
                ( { model | drafts = filed.drafts } |> owned for, Cmd.none, NoOut )

            else
                draftTyped text (owned for model)

        -- Typing in a thread: its others hear it, at most once every 2.5 s.
        TypedAt posix ->
            let
                ms =
                    Time.posixToMillis posix
            in
            -- (A time asked for words since sent is stale: nothing.)
            if String.trim model.draft /= "" && ms - model.typedAt >= 2500 then
                ( { model | typedAt = ms }, workspaceTyping (), NoOut )

            else
                ( model, Cmd.none, NoOut )

        TypingSeen typist posix ->
            let
                ms =
                    Time.posixToMillis posix
            in
            ( { model
                | now = ms
                , typing =
                    List.filter (\t -> t.id /= typist.userId) model.typing
                        ++ [ { id = typist.userId, name = typist.name, until = ms + 5000 } ]
              }
            , Cmd.none
            , NoOut
            )

        -- A lost "stopped" never sticks: each name goes five seconds after
        -- its last word.
        TypingTick posix ->
            let
                ms =
                    Time.posixToMillis posix
            in
            ( { model | now = ms, typing = List.filter (\t -> t.until > ms) model.typing }, Cmd.none, NoOut )

        OpenReactions messageId ->
            ( { model
                | reacting =
                    if model.reacting == Just messageId then
                        Nothing

                    else
                        Just messageId
              }
            , Cmd.none
            , NoOut
            )

        CloseReactions ->
            ( { model | reacting = Nothing }, Cmd.none, NoOut )

        React messageId reaction ->
            ( { model | reacting = Nothing }, W.react model.config messageId reaction Reacted, NoOut )

        Reacted (Ok r) ->
            reactionsLanded r model

        Reacted (Err _) ->
            ( model, Cmd.none, NoOut )

        Mention person ->
            case Text.mentionQuery model.draft of
                Just query ->
                    ( { model
                        | draft = String.dropRight (String.length query + 1) model.draft ++ "@" ++ person.name ++ " "
                        , mentionAt = 0
                      }
                    , workspaceFocus "av-input"
                    , NoOut
                    )

                Nothing ->
                    ( model, Cmd.none, NoOut )

        Refer thread ->
            case Text.refQuery model.draft of
                Just query ->
                    ( { model
                        | draft = String.dropRight (String.length query + 1) model.draft ++ "#" ++ String.fromInt thread.id ++ " "
                        , mentionAt = 0
                      }
                    , workspaceFocus "av-input"
                    , NoOut
                    )

                Nothing ->
                    ( model, Cmd.none, NoOut )

        GotRefThreads (Ok listing) ->
            ( { model | refThreads = listing.threads }, Cmd.none, NoOut )

        GotRefLinks (Ok links) ->
            ( { model | refLinks = links }, Cmd.none, NoOut )

        GotRefLinks (Err _) ->
            ( model, Cmd.none, NoOut )

        ReferLink ( kind, key, _ ) ->
            case Text.refQuery model.draft of
                Just query ->
                    ( { model
                        | draft = String.dropRight (String.length query + 1) model.draft ++ "#" ++ kind ++ ":" ++ key ++ " "
                        , mentionAt = 0
                      }
                    , workspaceFocus "av-input"
                    , NoOut
                    )

                Nothing ->
                    ( model, Cmd.none, NoOut )

        GotRefThreads (Err _) ->
            ( model, Cmd.none, NoOut )

        TogglePin threadId on ->
            -- At once in this tab; the server says so to the reader's others.
            ( setPinned threadId on { model | said = Nothing }
            , W.pin model.config threadId on (PinSaid on)
            , NoOut
            )

        PinSaid _ (Ok ()) ->
            ( model, Cmd.none, NoOut )

        CloseSaid ->
            ( { model | said = Nothing }, Cmd.none, NoOut )

        PinSaid on (Err err) ->
            -- Refused or lost: the list as the server has it.
            refused err
                { model
                    | said =
                        Just
                            ((if on then
                                "Not pinned. "

                              else
                                "Still pinned. "
                             )
                                ++ Api.errorMessage err
                            )
                }
                |> (\( m, c, o ) -> relist m |> (\( next, again, _ ) -> ( next, Cmd.batch [ c, again ], o )))

        MentionMove by ->
            let
                n =
                    List.length (pickChoices model)
            in
            ( { model | mentionAt = modBy (max 1 n) (model.mentionAt + by) }, Cmd.none, NoOut )

        MentionShut ->
            ( { model | mentionShut = True }, Cmd.none, NoOut )

        Composed _ ->
            send model.draft model

        Pressed words ->
            sendOnly words model

        PressedShortcut shortcut ->
            if shortcut.action == "attach" then
                ( model, File.Select.files [ "image/png", "image/jpeg", "image/webp", "image/gif" ] Picked, NoOut )

            else if shortcut.action == "archive" then
                -- "Archive?": the thread's card, checking. One a thread: a
                -- second press goes to the one there.
                case ( model.current, model.archiveAsking ) of
                    ( Just o, False ) ->
                        case Archive.liveCard o.messages of
                            Just ( _, card ) ->
                                ( model, workspaceFocus (Archive.cardId card), NoOut )

                            Nothing ->
                                ( { model | archiveAsking = True, said = Nothing }, W.archiveAsk model.config o.thread.id ArchiveAsked, NoOut )

                    _ ->
                        ( model, Cmd.none, NoOut )

            else
                sendOnly shortcut.label model

        Pick ->
            ( model, File.Select.files [ "image/png", "image/jpeg", "image/webp", "image/gif" ] Picked, NoOut )

        Picked file more ->
            attach (file :: more) model

        Previewed file url ->
            ( { model
                | attachments =
                    List.map
                        (\a ->
                            if a.file == file && a.url == "" then
                                { a | url = url }

                            else
                                a
                        )
                        model.attachments
              }
            , Cmd.none
            , NoOut
            )

        Unattach i ->
            ( { model | attachments = List.take i model.attachments ++ List.drop (i + 1) model.attachments }, Cmd.none, NoOut )

        DropContext ->
            ( { model | context = Nothing }, workspaceFocus "av-input", NoOut )

        DragOver on ->
            ( { model | dragging = on }, Cmd.none, NoOut )

        Sent ref (Ok { message, thread }) ->
            let
                -- A new thread's first message, answered while its
                -- composer is still the place shown: its thread opens.
                wasNew =
                    model.selected == Nothing && not (List.any (\p -> p.ref == ref && p.thread /= Nothing) model.pending)

                -- Only into the list it belongs in: a message into an
                -- archived thread leaves it archived (in the list only
                -- while archived threads are shown).
                shown threads =
                    if TL.keeps model.listView thread.archived then
                        upsertThread thread threads

                    else
                        threads

                landed =
                    { model
                        | pending = List.filter (\p -> p.ref /= ref) model.pending
                        , threads = shown model.threads
                    }
                        |> changed [ Since.Written thread.id ]
                        |> addMessage message
            in
            if wasNew then
                ( { landed | threads = shown landed.threads }
                , Cmd.none
                , Go (pathTo model (Route.Thread thread.id))
                )

            else if model.selected == Just thread.id then
                ( landed, workspaceScroll "smooth", NoOut )

            else
                ( landed, Cmd.none, NoOut )

        Sent ref (Err err) ->
            let
                tries =
                    model.pending |> List.filter (\p -> p.ref == ref) |> List.head |> Maybe.map .tries
            in
            case ( err, tries |> Maybe.andThen (\n -> Busy.again { code = Api.errorCode err, tries = n }) ) of
                -- Too busy to read it just now: it goes again by itself, a few times.
                ( _, Just wait ) ->
                    ( { model
                        | pending =
                            List.map
                                (\p ->
                                    if p.ref == ref then
                                        { p | tries = p.tries + 1 }

                                    else
                                        p
                                )
                                model.pending
                      }
                    , Process.sleep wait |> Task.perform (\_ -> Resend ref)
                    , NoOut
                    )

                ( Api.ApiError { message }, Nothing ) ->
                    ( { model
                        | pending =
                            List.map
                                (\p ->
                                    if p.ref == ref then
                                        { p | failed = True }

                                    else
                                        p
                                )
                                model.pending
                        , notice =
                            if List.any (\p -> p.ref == ref && p.thread == model.selected) model.pending then
                                Just message

                            else
                                model.notice
                      }
                    , Cmd.none
                    , NoOut
                    )

                ( _, Nothing ) ->
                    ( { model
                        | pending =
                            List.map
                                (\p ->
                                    if p.ref == ref then
                                        { p | failed = True }

                                    else
                                        p
                                )
                                model.pending
                      }
                    , Cmd.none
                    , NoOut
                    )

        -- Still on its way (not discarded meanwhile): sent again as it was.
        Resend ref ->
            case List.filter (\p -> p.ref == ref && not p.failed) model.pending of
                p :: _ ->
                    ( model
                    , W.post model.config p.thread { text = p.text, ref = p.ref, files = p.files } (Sent p.ref)
                    , NoOut
                    )

                [] ->
                    ( model, Cmd.none, NoOut )

        Retry ref ->
            case List.filter (\p -> p.ref == ref) model.pending of
                p :: _ ->
                    ( { model
                        | pending =
                            List.map
                                (\q ->
                                    if q.ref == ref then
                                        { q | failed = False, tries = 0 }

                                    else
                                        q
                                )
                                model.pending
                        , notice = Nothing
                      }
                    , Cmd.batch
                        [ W.post model.config p.thread { text = p.text, ref = p.ref, files = p.files } (Sent p.ref)

                        -- The caret stays in the box, as after a send.
                        , if Composer.refocus model.seen then
                            workspaceFocus "av-input"

                          else
                            Cmd.none
                        ]
                    , NoOut
                    )

                [] ->
                    ( model, Cmd.none, NoOut )

        -- (The caret goes back to the box, so a phone's keyboard stays.)
        Discard ref ->
            ( { model | pending = List.filter (\p -> p.ref /= ref) model.pending, notice = Nothing }
            , if Composer.refocus model.seen then
                workspaceFocus "av-input"

              else
                Cmd.none
            , NoOut
            )

        Answer id approve ->
            if model.answering /= Nothing then
                ( model, Cmd.none, NoOut )

            else
                ( { model | answering = Just id }, W.answer model.config id approve (Answered id), NoOut )

        Answered _ (Ok card) ->
            ( replaceMessage card { model | answering = Nothing }, Cmd.none, NoOut )

        Answered id (Err _) ->
            -- Answered already (another tap, another tab), or not the
            -- reader's to answer now: the page the card ends is read, however
            -- far back it is, so it shows what the server says.
            case model.current of
                Just o ->
                    let
                        since =
                            Since.ask model.since
                    in
                    ( { model | since = since }, W.fetchThread model.config o.thread.id (Just (id + 1)) (GotCard (Since.now since) id), NoOut )

                Nothing ->
                    ( { model | answering = Nothing }, Cmd.none, NoOut )

        ArchiveAsked (Ok message) ->
            ( addMessage message { model | archiveAsking = False } |> changed [ Since.Written message.threadId ], workspaceScroll "smooth", NoOut )

        ArchiveAsked (Err err) ->
            -- A card is there already (asked in another tab, or by someone
            -- else a moment ago), or the thread is archived: the thread is
            -- read again, so the page shows what the server says.
            let
                since =
                    Since.ask model.since
            in
            ( { model | archiveAsking = False, said = Just (Api.errorMessage err), since = since }
            , refetch { model | since = since }
            , NoOut
            )

        ArchiveTap messageId card tap ->
            case ( model.answering, model.current ) of
                ( Nothing, Just o ) ->
                    ( { model | answering = Just messageId, said = Nothing }
                    , W.archiveTap model.config o.thread.id { card = card.id, at = card.at, archive = tap == Archive.TapArchive } (ArchiveTapped messageId)
                    , NoOut
                    )

                _ ->
                    ( model, Cmd.none, NoOut )

        ArchiveTapped _ (Ok tapped) ->
            let
                landed =
                    { model | answering = Nothing }
                        |> (\m -> tapped.message |> Maybe.map (\card -> replaceMessage card m) |> Maybe.withDefault m)
                        |> addMessage tapped.answer
                        |> changed [ Since.Written tapped.answer.threadId ]

                archived =
                    tapped.message |> Maybe.andThen .archive |> Maybe.map (\card -> card.state == "archived") |> Maybe.withDefault False
            in
            -- Archived: out of the open list (the lobby says so too), and
            -- the reader stays in the thread, under its new head.
            if archived then
                ( { landed | threads = archivedRow tapped.answer.threadId True landed } |> markArchived tapped.answer.threadId True
                , workspaceScroll "keep"
                , NoOut
                )

            else
                ( landed, workspaceScroll "keep", NoOut )

        ArchiveTapped _ (Err err) ->
            -- Closed already (another tap, another tab), changed by the
            -- agent since it was drawn, or not the reader's to tap: the
            -- thread is read again, so the card shows what the server says.
            let
                since =
                    Since.ask model.since
            in
            ( { model | answering = Nothing, said = Just (Api.errorMessage err), since = since }
            , refetch { model | since = since }
            , NoOut
            )

        RecordEdit ->
            case model.current |> Maybe.andThen .record of
                Just record ->
                    ( { model | recordEdit = Just (Archive.draftOf record) }, workspaceFocus "av-arch-summary", NoOut )

                Nothing ->
                    ( model, Cmd.none, NoOut )

        RecordEditCancel ->
            ( { model | recordEdit = Nothing }, workspaceFocus "av-arch-edit", NoOut )

        RecordSummary text ->
            ( { model | recordEdit = Maybe.map (\d -> { d | summary = text, error = Nothing }) model.recordEdit }, Cmd.none, NoOut )

        RecordQuestions text ->
            ( { model | recordEdit = Maybe.map (\d -> { d | questions = text, error = Nothing }) model.recordEdit }, Cmd.none, NoOut )

        RecordSave ->
            case ( model.recordEdit, model.current ) of
                ( Just draft, Just o ) ->
                    if draft.busy then
                        ( model, Cmd.none, NoOut )

                    else
                        ( { model | recordEdit = Just { draft | busy = True, error = Nothing } }
                        , W.saveRecord model.config o.thread.id (Archive.saving draft o.record) (RecordSaved o.thread.id)
                        , NoOut
                        )

                _ ->
                    ( model, Cmd.none, NoOut )

        RecordSaved threadId (Ok record) ->
            ( setRecord threadId (Just record) { model | recordEdit = Nothing }, workspaceFocus "av-arch-edit", NoOut )

        RecordSaved _ (Err err) ->
            if Api.errorCode err == "record_changed" then
                -- Someone else saved first. What was typed stays; the
                -- thread is read again, so theirs is under the fields (if
                -- it was not heard already), and Save is then made from it.
                let
                    since =
                        Since.ask model.since
                in
                ( { model | recordEdit = Maybe.map (\d -> { d | busy = False, error = Nothing }) model.recordEdit, since = since }
                , refetch { model | since = since }
                , NoOut
                )

            else
                ( { model | recordEdit = Maybe.map (\d -> { d | busy = False, error = Just (Api.errorMessage err) }) model.recordEdit }, Cmd.none, NoOut )

        OpenImage imageId ->
            if Viewer.indexOf imageId (shownImages model) == Nothing then
                ( model, Cmd.none, NoOut )

            else
                -- A failure is asked again on every opening (a minute's
                -- limit passes; a network comes back).
                ( { model | viewer = Just imageId, viewerFailed = Set.empty, reviewTray = False, viewerFrom = Nothing }
                , Cmd.batch [ workspaceViewer "open", workspaceFocus Viewer.dialogId ]
                , NoOut
                )

        CloseImage ->
            closeViewer True model

        ViewerStep by source ->
            case model.viewer of
                Just imageId ->
                    let
                        shown =
                            shownImages model
                    in
                    case Viewer.indexOf imageId shown |> Maybe.andThen (\at -> Viewer.neighbour at by shown |> Maybe.map (Tuple.pair at)) of
                        Just ( at, next ) ->
                            let
                                nextAt =
                                    at + by

                                -- The arrow that was pressed (or held the
                                -- focus) is disabled at the end: the focus
                                -- goes to the dialog, never out of it.
                                -- So is the stage, which goes with its image.
                                spent =
                                    case source of
                                        Just arrowId ->
                                            arrowId == Viewer.stageId || not (List.member arrowId (Viewer.controls nextAt (List.length shown)))

                                        Nothing ->
                                            False
                            in
                            ( { model | viewer = Just next.image.id }
                            , if spent then
                                workspaceFocus Viewer.dialogId

                              else
                                Cmd.none
                            , NoOut
                            )

                        Nothing ->
                            ( model, Cmd.none, NoOut )

                Nothing ->
                    ( model, Cmd.none, NoOut )

        -- A grid's move (across variants, across pages); off a grid, a
        -- move across is a step and a move down is nothing.
        ViewerMove dx dy source ->
            case model.viewer of
                Just imageId ->
                    let
                        shown =
                            shownImages model

                        current =
                            Viewer.indexOf imageId shown |> Maybe.andThen (\at -> List.drop at shown |> List.head)
                    in
                    case current |> Maybe.andThen .grid of
                        Just g ->
                            case Viewer.gridTarget g dx dy of
                                Just next ->
                                    let
                                        landed =
                                            shown |> List.filter (\s -> s.image.id == next) |> List.head |> Maybe.andThen .grid

                                        -- The control pressed is spent at the edge: the focus to the dialog.
                                        -- So is the stage, which goes with its image.
                                        spent =
                                            case ( source, landed ) of
                                                ( Just from, Just lg ) ->
                                                    from == Viewer.stageId || Viewer.gridTarget lg dx dy == Nothing

                                                _ ->
                                                    False
                                    in
                                    ( { model | viewer = Just next }
                                    , if spent then
                                        workspaceFocus Viewer.dialogId

                                      else
                                        Cmd.none
                                    , NoOut
                                    )

                                Nothing ->
                                    ( model, Cmd.none, NoOut )

                        Nothing ->
                            if dy == 0 then
                                update (ViewerStep dx source) model

                            else
                                ( model, Cmd.none, NoOut )

                Nothing ->
                    ( model, Cmd.none, NoOut )

        ViewerJump imageId ->
            ( { model | viewer = Just imageId, viewerMap = False }, Cmd.none, NoOut )

        ViewerMap large ->
            -- What was pressed is gone with either: the focus to the dialog.
            ( { model | viewerMap = large }, workspaceFocus Viewer.dialogId, NoOut )

        ViewerLoaded imageId ->
            ( { model | viewerLoaded = Set.insert imageId model.viewerLoaded }, Cmd.none, NoOut )

        ViewerFailed imageId ->
            ( { model | viewerFailed = Set.insert imageId model.viewerFailed }, Cmd.none, NoOut )

        ViewerFocus elementId ->
            ( model, workspaceFocus elementId, NoOut )

        ViewerKey pressed ->
            case pressed of
                Review.PickWhole ->
                    case viewerPick model of
                        Just ( g, _ ) ->
                            update (ReviewMsg g.messageId (Review.pickAll g g.variant)) model

                        Nothing ->
                            ( model, Cmd.none, NoOut )

                Review.TogglePick ->
                    case viewerPick model of
                        Just ( g, imageId ) ->
                            update (ReviewMsg g.messageId (Review.Pick imageId)) model

                        Nothing ->
                            ( model, Cmd.none, NoOut )

                Review.Move dx dy ->
                    update (ViewerMove dx dy Nothing) model

                Review.LeaveField ->
                    ( model
                    , workspaceFocus
                        (if model.reviewTray then
                            Review.trayId

                         else
                            Viewer.dialogId
                        )
                    , NoOut
                    )

                Review.CloseTray ->
                    update (ReviewTray False) model

                Review.CloseViewer ->
                    update Escape model

                Review.NoKey ->
                    ( model, Cmd.none, NoOut )

        ViewerStaged reviewed stage ->
            ( { model | viewerStages = Viewer.staged reviewed stage model.viewerStages }, Cmd.none, NoOut )

        -- The open image's mode, chosen. A stage that stops scrolling
        -- stops taking the focus: the dialog has it then.
        ViewerMode mode source ->
            ( { model | viewerChosen = Just mode }
            , if mode == Viewer.Fit && source == Just Viewer.stageId then
                workspaceFocus Viewer.dialogId

              else
                Cmd.none
            , NoOut
            )

        ViewerToggleMode source ->
            case viewerLook model of
                Just { mode, differ } ->
                    if differ then
                        update
                            (ViewerMode
                                (case mode of
                                    Viewer.Fit ->
                                        Viewer.FullWidth

                                    Viewer.FullWidth ->
                                        Viewer.Fit
                                )
                                (Just source)
                            )
                            model

                    else
                        ( model, Cmd.none, NoOut )

                Nothing ->
                    ( model, Cmd.none, NoOut )

        ViewerScroll scroll ->
            ( model
            , Browser.Dom.getViewportOf Viewer.stageId
                |> Task.andThen
                    (\at ->
                        Browser.Dom.setViewportOf Viewer.stageId
                            0
                            (Viewer.scrollTo scroll { top = at.viewport.y, view = at.viewport.height, whole = at.scene.height })
                    )
                |> Task.attempt (\_ -> ViewerScrolled)
            , NoOut
            )

        ViewerScrolled ->
            ( model, Cmd.none, NoOut )

        ReviewMsg gridId Review.Send ->
            let
                draft =
                    reviewDraft gridId model
            in
            case ( model.current, reviewGrid gridId model ) of
                ( Just o, Just g ) ->
                    let
                        marks =
                            Review.rows g draft
                    in
                    if Review.canSend marks draft then
                        ( { model | reviewDrafts = Dict.insert gridId { draft | sending = True, error = Nothing } model.reviewDrafts }
                        , Api.post model.config
                            (model.config.apiBase ++ "/threads/" ++ String.fromInt o.thread.id ++ "/grids/" ++ String.fromInt gridId ++ "/review")
                            (Review.encodeBody marks draft)
                            (D.field "message" W.messageDecoder)
                            (ReviewSent gridId)
                        , NoOut
                        )

                    else
                        ( model, Cmd.none, NoOut )

                _ ->
                    ( model, Cmd.none, NoOut )

        ReviewMsg gridId rmsg ->
            let
                next =
                    Review.update rmsg (reviewDraft gridId model)
                        -- A pick on a grid that asks for none is not kept.
                        |> Review.unpicked (reviewAsk gridId model)
                        |> (\d ->
                                if Review.isBlank d then
                                    d

                                else
                                    Review.withId (Dict.get gridId model.reviewIds |> Maybe.withDefault "") d
                           )

                -- Discarded with the tray open: the tray has nothing to
                -- show, and the focus goes back to its button.
                discarded =
                    rmsg == Review.Discard
            in
            ( { model
                | reviewNoting =
                    -- Written on another cell than the one the field
                    -- took the focus on (the viewer moved under it):
                    -- Cancel puts back that cell's note, not the first's.
                    case ( rmsg, model.reviewNoting ) of
                        ( Review.Note imageId _, Just was ) ->
                            if was.image == imageId then
                                model.reviewNoting

                            else
                                Just (Review.noting was.compact imageId (reviewDraft gridId model))

                        _ ->
                            model.reviewNoting
                , reviewDrafts =
                    if Review.isBlank next && Dict.isEmpty next.marks && next.comment == "" then
                        Dict.remove gridId model.reviewDrafts

                    else
                        Dict.insert gridId next model.reviewDrafts
                , reviewTray = model.reviewTray && not discarded
              }
            , Cmd.batch
                [ stashReview model.me gridId next

                -- A draft begun with no id at hand (its grid came live,
                -- after the thread's load asked): this browser is asked,
                -- and its answer gives the draft one.
                , if next.id == "" && not (Review.isBlank next) && model.me /= "" then
                    workspaceUnstash (Review.stashKey model.me gridId)

                  else
                    Cmd.none
                , if discarded && model.reviewTray then
                    workspaceFocus "av-viewer-tray"

                  else
                    case rmsg of
                        -- The row cleared took the focus with it.
                        Review.Clear _ ->
                            workspaceFocus Review.trayId

                        _ ->
                            Cmd.none
                ]
            , NoOut
            )

        ReviewNoting compact ->
            ( case ( model.reviewNoting, viewerCell model ) of
                ( Nothing, Just ( g, imageId ) ) ->
                    { model | reviewNoting = Just (Review.noting compact imageId (reviewDraft g.messageId model)) }

                _ ->
                    model
            , Cmd.none
            , NoOut
            )

        ReviewNoteLeft ->
            ( { model | reviewNoting = Nothing }, Cmd.none, NoOut )

        -- Done: the field is left (its blur ends the noting), as Enter
        -- leaves it.
        ReviewNoteDone ->
            ( model, workspaceFocus Viewer.dialogId, NoOut )

        -- Cancel: the note as it was before it was written in, and the
        -- field left.
        ReviewNoteCancel ->
            case ( model.reviewNoting, viewerCell model ) of
                ( Just was, Just ( g, _ ) ) ->
                    let
                        ( next, cmd, out ) =
                            update (ReviewMsg g.messageId (Review.cancelNote was)) model
                    in
                    ( next, Cmd.batch [ cmd, workspaceFocus Viewer.dialogId ], out )

                _ ->
                    ( model, workspaceFocus Viewer.dialogId, NoOut )

        ReviewTray shown ->
            ( { model | reviewTray = shown && viewerCell model /= Nothing, viewerMap = False }
            , workspaceFocus
                (if shown then
                    Review.trayId

                 else
                    "av-viewer-tray"
                )
            , NoOut
            )

        -- From the tray, to a cell: the tray shuts so the cell is seen.
        ReviewGo imageId ->
            ( { model | viewer = Just imageId, reviewTray = False }, workspaceFocus Viewer.dialogId, NoOut )

        -- The grid's line in the thread: the viewer on the first cell
        -- marked (else the grid's first), the tray open on a draft.
        ReviewOpen gridId withTray ->
            case reviewGrid gridId model of
                Just g ->
                    let
                        first =
                            case Review.rows g (reviewDraft gridId model) of
                                r :: _ ->
                                    Just r.imageId

                                [] ->
                                    g.cells |> List.sortBy (\c -> ( c.page, c.variant )) |> List.head |> Maybe.map .imageId
                    in
                    case first of
                        Just imageId ->
                            if Viewer.indexOf imageId (shownImages model) == Nothing then
                                ( model, Cmd.none, NoOut )

                            else
                                ( { model
                                    | viewer = Just imageId
                                    , viewerFailed = Set.empty
                                    , reviewTray = withTray
                                    , viewerFrom = Just ("av-review-line-" ++ String.fromInt gridId)
                                  }
                                , Cmd.batch
                                    [ workspaceViewer "open"
                                    , workspaceFocus
                                        (if withTray then
                                            Review.trayId

                                         else
                                            Viewer.dialogId
                                        )
                                    ]
                                , NoOut
                                )

                        Nothing ->
                            ( model, Cmd.none, NoOut )

                Nothing ->
                    ( model, Cmd.none, NoOut )

        -- A sent review's row: the viewer on that cell of the grid; the
        -- focus comes back to the row.
        ReviewItem from imageId ->
            if Viewer.indexOf imageId (shownImages model) == Nothing then
                ( model, Cmd.none, NoOut )

            else
                ( { model | viewer = Just imageId, viewerFailed = Set.empty, reviewTray = False, viewerFrom = Just from }
                , Cmd.batch [ workspaceViewer "open", workspaceFocus Viewer.dialogId ]
                , NoOut
                )

        -- Sent: the draft is forgotten here and in this browser, the
        -- viewer closes, and the review is the thread's newest message.
        ReviewSent gridId (Ok message) ->
            let
                ( closed, closing, _ ) =
                    -- The draft's id is spent with it: the next draft's is
                    -- the one this browser answers the forgetting with.
                    closeViewer True { model | reviewDrafts = Dict.remove gridId model.reviewDrafts, reviewIds = Dict.remove gridId model.reviewIds }
            in
            ( addMessage message closed |> (\m -> { m | below = 0 })
            , Cmd.batch [ closing, workspaceStash { key = Review.stashKey model.me gridId, value = "" }, workspaceScroll "smooth" ]
            , NoOut
            )

        -- The draft's id already has a review that is not this one: the
        -- draft stays as it is, takes a fresh id (this browser is
        -- asked), and the tray says so. Nothing is cleared.
        ReviewSent gridId (Err (Api.ApiError refusal)) ->
            if refusal.code == "draft_sent" then
                let
                    kept =
                        Review.resent (reviewAsk gridId model) (reviewDraft gridId model)
                in
                ( { model | reviewDrafts = Dict.insert gridId kept model.reviewDrafts, reviewIds = Dict.remove gridId model.reviewIds }
                , Cmd.batch [ stashReview model.me gridId kept, workspaceUnstash (Review.stashKey model.me gridId) ]
                , NoOut
                )

            else
                ( { model | reviewDrafts = Dict.update gridId (Maybe.map (\d -> { d | sending = False, error = Just refusal.message })) model.reviewDrafts }
                , Cmd.none
                , NoOut
                )

        ReviewSent gridId (Err err) ->
            ( { model | reviewDrafts = Dict.update gridId (Maybe.map (\d -> { d | sending = False, error = Just (Api.errorMessage err) })) model.reviewDrafts }
            , Cmd.none
            , NoOut
            )

        Escape ->
            if viewerShown model then
                closeViewer True model

            else if model.card /= Nothing then
                update (CardMsg PersonCard.Closed) model

            else
                ( { model | renaming = Nothing, reacting = Nothing, who = Nothing }, Cmd.none, NoOut )

        CardMsg (PersonCard.Pressed person from) ->
            ( model, PersonCard.place CardMsg Ignored person from, NoOut )

        CardMsg (PersonCard.Placed card) ->
            ( { model | card = Just card, hover = PersonHover.init, reacting = Nothing, who = Nothing }, workspaceFocus PersonCard.cardId, NoOut )

        -- The focus back where it was.
        CardMsg PersonCard.Closed ->
            ( { model | card = Nothing }
            , model.card |> Maybe.andThen .from |> Maybe.map workspaceFocus |> Maybe.withDefault Cmd.none
            , NoOut
            )

        CardMsg (PersonCard.Wrapped to) ->
            ( model, workspaceFocus to, NoOut )

        HoverDue turn ->
            ( { model | hover = PersonHover.due turn model.hover }, Cmd.none, NoOut )

        Ignored ->
            ( model, Cmd.none, NoOut )

        Jump ->
            let
                ( next, cmd ) =
                    reading Reading.Jumped model
            in
            ( next, cmd, NoOut )

        DeskMsg m ->
            let
                ( desk, cmd, out ) =
                    Desk.update (deskContext model) m model.desk

                next =
                    { model | desk = desk }

                cmds =
                    Cmd.map DeskMsg cmd
            in
            case out of
                Desk.None ->
                    ( next, cmds, NoOut )

                Desk.Replace query ->
                    ( next, cmds, Replace (pathTo model (Route.Search query)) )

                Desk.Push query ->
                    ( next, cmds, Go (pathTo model (Route.Search query)) )

                Desk.Back ->
                    ( next, cmds, GoBack )

                Desk.Leave ->
                    case Back.escape { came = model.deskCame, thread = Desk.bannerThread desk } of
                        Back.History ->
                            ( next, cmds, GoBack )

                        Back.Thread id ->
                            ( next, cmds, Go (pathTo model (Route.Thread id)) )

                        Back.Chat ->
                            ( next, cmds, Go (pathTo model Route.Inbox) )

                Desk.OpenDoc slug words ->
                    let
                        ( found, findCmd ) =
                            findDoc (Address.Doc slug) words next
                    in
                    ( found, Cmd.batch [ cmds, findCmd ], Go (foundPath found (Route.Docs (Route.DocPage slug))) )

                Desk.OpenSkill name words ->
                    let
                        ( found, findCmd ) =
                            findDoc (Address.Skill name) words next
                    in
                    ( found, Cmd.batch [ cmds, findCmd ], Go (foundPath found (Route.Skill name)) )

                Desk.OpenThread id message ->
                    let
                        ( found, findCmd ) =
                            findIn id message next
                    in
                    ( found, Cmd.batch [ cmds, findCmd ], Go (foundPath found (Route.Thread id)) )

                -- A thread about the words: they are its first, unless
                -- the composer already holds something.
                Desk.StartThread words ->
                    -- (The new thread's own box: the words under the
                    -- Desk, a thread's, stay with their thread. Words
                    -- already in that box are kept, after the search's.)
                    ( if draftPlace next == Just Composer.New then
                        { next
                            | releasesOpen = False
                            , draft = about words next.draft
                        }

                      else
                        { next
                            | composing = True
                            , releasesOpen = False
                            , drafts = Dict.insert 0 (about words (Dict.get 0 next.drafts |> Maybe.withDefault "")) next.drafts
                        }
                    , Cmd.batch [ cmds, workspaceFocus "av-input" ]
                    , Go (pathTo model Route.Inbox)
                    )

        DeskAddress query ->
            ( model, Cmd.none, Replace (pathTo model (Route.Search query)) )

        FindStep by ->
            case model.finding of
                Just f ->
                    case f.matches of
                        Just held ->
                            let
                                to =
                                    Select.step by held.ids f.message

                                stepped =
                                    { model | finding = Just { f | message = to, back = backAt (Address.Thread f.thread) to f.back } }
                            in
                            -- The address says which match: a reload is at it.
                            sought ( stepped, Cmd.none, Replace (foundPath stepped (Route.Thread f.thread)) )

                        Nothing ->
                            ( model, Cmd.none, NoOut )

                Nothing ->
                    ( model, Cmd.none, NoOut )

        FindNext ->
            let
                -- From the doc or the skill read, else from the thread shown.
                next =
                    case ( model.docFinding, (model.docFinding |> Maybe.andThen (.pick >> pickRoute)) == Just model.at ) of
                        ( Just f, True ) ->
                            nextResult f.pick f.results |> Maybe.map (Tuple.pair (String.words (String.toLower f.q)))

                        _ ->
                            model.finding |> Maybe.andThen (\f -> nextResult (Address.Thread f.thread) f.results |> Maybe.map (Tuple.pair (String.words (String.toLower f.q))))
            in
            case next of
                Just ( words, row ) ->
                    case row.pick of
                        Address.Thread id ->
                            let
                                ( found, findCmd ) =
                                    findIn id (List.head row.messages) model
                            in
                            ( found, findCmd, Go (foundPath found (Route.Thread id)) )

                        Address.Doc slug ->
                            let
                                ( found, findCmd ) =
                                    findDoc row.pick (List.filter (\w -> not (String.contains ":" w)) words) model
                            in
                            ( found, findCmd, Go (foundPath found (Route.Docs (Route.DocPage slug))) )

                        Address.Skill name ->
                            let
                                ( found, findCmd ) =
                                    findDoc row.pick (List.filter (\w -> not (String.contains ":" w)) words) model
                            in
                            ( found, findCmd, Go (foundPath found (Route.Skill name)) )

                Nothing ->
                    ( model, Cmd.none, NoOut )

        FindClose ->
            ( { model | finding = Nothing, docFinding = Nothing }
            , Cmd.batch
                [ unmark
                , workspaceFind { root = model.docFinding |> Maybe.map (.pick >> pickRoot) |> Maybe.withDefault docRoot, words = [], message = Nothing, n = 0, row = Nothing }
                ]
            , -- The address no longer carries the search.
              if model.finding /= Nothing || model.docFinding /= Nothing then
                Replace (pathTo model model.at)

              else
                NoOut
            )

        GotFindResults back result ->
            case result of
                Ok got ->
                    let
                        resultRows =
                            SApi.rows got.hits

                        -- (The strip's own search may have been stepped
                        -- to another message meanwhile: the same search.)
                        same f =
                            sameSearch f.back back && f.results == []

                        desk =
                            model.desk

                        -- A doc's words as the search found them in it
                        -- ("cropped" for "crop"), as the Desk marks them.
                        docWords f =
                            got.hits
                                |> List.filterMap
                                    (\hit ->
                                        case hit of
                                            SApi.DocHit d ->
                                                if Address.Doc d.slug == f.pick then
                                                    Just (SApi.hitWords hit)

                                                else
                                                    Nothing

                                            SApi.SkillHit s ->
                                                if Address.Skill s.name == f.pick then
                                                    Just (SApi.hitWords hit)

                                                else
                                                    Nothing

                                            SApi.ThreadHit _ ->
                                                Nothing
                                    )
                                |> List.head
                                |> Maybe.withDefault []
                                -- And every word of the search besides: its
                                -- row shows two snippets, the text may hold
                                -- the other words elsewhere.
                                |> (\w -> SApi.both w (SApi.plainWords (Address.fromQuery f.back).q))

                        docFound =
                            model.docFinding
                                |> Maybe.map
                                    (\f ->
                                        if same f then
                                            { f | results = resultRows, q = got.read.q, words = docWords f, n = desk.finds + 1 }

                                        else
                                            f
                                    )

                        remarked =
                            docFound /= model.docFinding
                    in
                    ( { model
                        | finding =
                            model.finding
                                |> Maybe.map
                                    (\f ->
                                        if same f then
                                            { f | results = resultRows, q = got.read.q }

                                        else
                                            f
                                    )
                        , docFinding = docFound
                        , desk =
                            if remarked then
                                { desk | finds = desk.finds + 1 }

                            else
                                desk
                      }
                    , case ( remarked, docFound ) of
                        ( True, Just f ) ->
                            workspaceFind { root = docRoot, words = f.words, message = Nothing, n = f.n, row = Nothing }

                        _ ->
                            Cmd.none
                    , NoOut
                    )

                Err _ ->
                    ( model, Cmd.none, NoOut )

        GotFindMatches thread result ->
            case ( model.finding, result ) of
                ( Just f, Ok got ) ->
                    if f.thread == thread then
                        let
                            shown =
                                f.results |> List.filter (\r -> r.pick == Address.Thread thread) |> List.concatMap .messages

                            -- The address named no message, or one that
                            -- does not match: the nearest that does, as
                            -- the Desk settles, so it is ringed and counted.
                            message =
                                Select.settle got.ids shown f.message

                            settled =
                                { model | finding = Just { f | matches = Just got, message = message, back = backAt (Address.Thread thread) message f.back } }
                        in
                        sought
                            ( settled
                            , Cmd.none
                            , if message /= f.message && model.at == Route.Thread thread && not model.desk.on then
                                Replace (foundPath settled (Route.Thread thread))

                              else
                                NoOut
                            )

                    else
                        ( model, Cmd.none, NoOut )

                _ ->
                    ( model, Cmd.none, NoOut )

        SearchStep id ->
            ( model, workspaceFocus (searchStepId id), NoOut )

        SearchFold first ->
            ( { model
                | current =
                    model.current
                        |> Maybe.map
                            (\o ->
                                { o
                                    | unfolded =
                                        if Set.member first o.unfolded then
                                            Set.remove first o.unfolded

                                        else
                                            Set.insert first o.unfolded
                                }
                            )
              }
            , -- Opened as the last thing in the thread, the list would be
              -- below the pane: it is brought into view (its nearest edge).
              if Maybe.map (\o -> Set.member first o.unfolded) model.current == Just False then
                workspaceScroll ("into:av-search-steps-" ++ String.fromInt first)

              else
                Cmd.none
            , NoOut
            )

        LoadOlder ->
            case model.current of
                Just o ->
                    if o.older /= Nothing || not o.more then
                        ( model, Cmd.none, NoOut )

                    else
                        let
                            since =
                                Since.ask model.since
                        in
                        ( { model | since = since, current = Just { o | older = Just (Since.now since) } }
                        , Cmd.batch
                            [ workspaceScroll "hold"
                            , W.fetchThread model.config o.thread.id (List.head o.messages |> Maybe.map .id) (GotOlder (Since.now since))
                            ]
                        , NoOut
                        )

                Nothing ->
                    ( model, Cmd.none, NoOut )

        -- Leaving a new thread unsent throws away its images (a camera's
        -- picture too) and where it was taken; the words are kept.
        Back ->
            if onReleases model then
                ( model, Cmd.none, Go (pathTo model Route.Inbox) )

            else if model.composing then
                ( leaveComposer model, Cmd.none, NoOut )

            else
                ( model, Cmd.none, Go (pathTo model Route.Inbox) )

        -- The plus, from anywhere (a thread, the Releases tab): the new
        -- thread's composer, on the Inbox at /workspace.
        NewThread ->
            if model.selected == Nothing then
                -- The words are the new thread's own, kept from the last
                -- one left unsent (`draftFollows`).
                ( { model | composing = True, releasesOpen = False, attachments = [], context = Nothing }
                , workspaceFocus "av-input"
                , if model.releasesOpen then
                    Go (pathTo model Route.Inbox)

                  else
                    NoOut
                )

            else
                ( { model | composing = True, releasesOpen = False }, workspaceFocus "av-input", Go (pathTo model Route.Inbox) )

        StartRename ->
            ( { model | renaming = Maybe.map (\o -> o.thread.title) model.current }, workspaceFocus "av-rename", NoOut )

        RenameChanged text ->
            ( { model | renaming = Just text }, Cmd.none, NoOut )

        SaveRename ->
            case ( model.renaming, model.selected ) of
                ( Just text, Just id ) ->
                    if String.trim text == "" then
                        ( { model | renaming = Nothing }, Cmd.none, NoOut )

                    else
                        ( { model | renaming = Nothing }, W.rename model.config id text Renamed, NoOut )

                _ ->
                    ( { model | renaming = Nothing }, Cmd.none, NoOut )

        CancelRename ->
            ( { model | renaming = Nothing }, Cmd.none, NoOut )

        Renamed (Ok thread) ->
            ( retitle thread.id thread.title model, Cmd.none, NoOut )

        Renamed (Err _) ->
            ( model, Cmd.none, NoOut )

        Archive ->
            case model.selected of
                Just id ->
                    ( { model | threads = archivedRow id True model, since = Since.archived id True model.since }, W.archive model.config id Archived, Go (pathTo model Route.Inbox) )

                Nothing ->
                    ( model, Cmd.none, NoOut )

        Archived _ ->
            ( model, Cmd.none, NoOut )

        Unarchive ->
            case model.selected of
                Just id ->
                    ( model, W.unarchive model.config id Unarchived, NoOut )

                Nothing ->
                    ( model, Cmd.none, NoOut )

        Unarchived (Ok thread) ->
            -- It reads as before; only its row changes: back in the open
            -- list (asked again), or undimmed where archived ones show.
            { model | threads = archivedRow thread.id False model, recordEdit = Nothing }
                |> markArchived thread.id False
                |> (\m ->
                        -- Its summary stays; nobody archived it now (the
                        -- channel's `record` says the same).
                        case m.current |> Maybe.andThen .record of
                            Just record ->
                                setRecord thread.id (Just { record | archivedMs = Nothing, archivedBy = Nothing }) m

                            Nothing ->
                                m
                   )
                |> backInList

        Unarchived (Err _) ->
            ( model, Cmd.none, NoOut )

        Marked _ ->
            ( model, Cmd.none, NoOut )

        PickRelease version ->
            ( { model | releasePick = Just version }, Cmd.none, NoOut )

        ReleaseBack ->
            ( { model | releasePick = Nothing }, Cmd.none, NoOut )

        GotReleases (Ok page) ->
            -- The newest page, again or for the first time: older pages
            -- start over from its cursor.
            ( { model | releases = Just page, releasesOlder = [], releasesMore = page.more, releasesFailed = False }, Cmd.none, NoOut )

        GotReleases (Err _) ->
            -- Never the unknown page: mid-roll an older machine has no
            -- releases door and says 404 to a role-holder. Who may see the
            -- Workspace at all is the route's gate and the list's read.
            ( { model | releasesFailed = True }, Cmd.none, NoOut )

        SettingsMsg m ->
            case model.settings of
                Just panel ->
                    let
                        ( next, cmd, out ) =
                            Settings.update m panel
                    in
                    ( { model | settings = Just next }
                    , Cmd.map SettingsMsg cmd
                    , case out of
                        Settings.NoOut ->
                            NoOut

                        Settings.LogOutEverywhere ->
                            LogOutEverywhere

                        Settings.LogoChanged logo ->
                            LogoChanged logo
                    )

                Nothing ->
                    ( model, Cmd.none, NoOut )

        TeamMsg m ->
            case model.team of
                Just team ->
                    let
                        ( next, cmd, out ) =
                            Team.update (isOwner model) m team
                    in
                    ( { model | team = Just next }
                    , Cmd.map TeamMsg cmd
                    , case out of
                        Team.NoOut ->
                            NoOut

                        Team.Left ->
                            Gone
                    )

                Nothing ->
                    ( model, Cmd.none, NoOut )

        SkillsMsg m ->
            case model.skills of
                Just skills ->
                    let
                        ( next, cmd ) =
                            Skills.update m skills
                    in
                    ( { model
                        | skills = Just next

                        -- A skill that is not there (a sync removed it) is
                        -- not kept among the Desk's results either: Back
                        -- to the Desk does not show its row or its text.
                        , desk =
                            case ( Skills.missing next, model.at ) of
                                ( True, Route.Skill name ) ->
                                    Desk.forget name model.desk

                                _ ->
                                    model.desk
                      }
                    , Cmd.map SkillsMsg cmd
                    , NoOut
                    )

                Nothing ->
                    ( model, Cmd.none, NoOut )

        Move to ->
            case ( model.current, model.moving ) of
                ( Just o, False ) ->
                    ( { model | moving = True }, W.moveThread model.config o.thread.id to Moved, NoOut )

                _ ->
                    ( model, Cmd.none, NoOut )

        Moved (Ok r) ->
            let
                added =
                    addMessage r.message { model | moving = False }
            in
            ( reowned r.thread added, workspaceScroll "smooth", NoOut )

        Moved (Err e) ->
            ( { model | moving = False, notice = Just (Api.errorMessage e) }, Cmd.none, NoOut )

        RetryReleases ->
            ( { model | releasesFailed = False }, R.fetch model.config Nothing GotReleases, NoOut )

        OlderReleases ->
            case ( model.releasesMore, model.releasesLoadingOlder ) of
                ( Just before, False ) ->
                    ( { model | releasesLoadingOlder = True }, R.fetch model.config (Just before) GotOlderReleases, NoOut )

                _ ->
                    ( model, Cmd.none, NoOut )

        GotOlderReleases (Ok page) ->
            ( { model
                | releasesOlder = model.releasesOlder ++ page.releases
                , releasesMore = page.more
                , releasesLoadingOlder = False
              }
            , Cmd.none
            , NoOut
            )

        GotOlderReleases (Err _) ->
            ( { model | releasesLoadingOlder = False }, Cmd.none, NoOut )

        Ignore ->
            ( model, Cmd.none, NoOut )

        FormMsg threadId formId fmsg ->
            formMsg threadId formId fmsg model

        FormSent formId (Ok asked) ->
            ( { model | formDrafts = Dict.remove formId model.formDrafts } |> replaceMessage asked
            , workspaceStash { key = Form.stashKey model.me formId, value = "" }
            , NoOut
            )

        FormSent formId (Err err) ->
            ( { model | formDrafts = Dict.update formId (Maybe.map (\d -> { d | sending = False, error = Just (Api.errorMessage err) })) model.formDrafts }
            , Cmd.none
            , NoOut
            )

        ChatMsg m ->
            let
                ( next, cmd, _ ) =
                    Q.update { config = model.config, now = model.now } m model.chat
            in
            ( { model | chat = next }, Cmd.map ChatMsg cmd, NoOut )

        Looked visibility ->
            looked (visibility == Browser.Events.Visible) model

        DocsMsg m ->
            case model.docs of
                Just d ->
                    let
                        ( next, cmd, go ) =
                            Docs.update (docsContext model) m d
                    in
                    ( { model
                        | docs = Just next
                        , said =
                            case ( m, Docs.pinRefused m ) of
                                ( Docs.Pin _ _ _ _, _ ) ->
                                    Nothing

                                ( _, Just words ) ->
                                    Just words

                                ( _, Nothing ) ->
                                    model.said
                      }
                    , Cmd.map DocsMsg cmd
                    , case go of
                        Just path ->
                            Go path

                        Nothing ->
                            NoOut
                    )

                Nothing ->
                    ( model, Cmd.none, NoOut )


{-| The list's first page (or the page after a cursor) of the threads its
view shows: the open ones, the archived, or both together.
-}
fetchList : Model -> Maybe String -> Cmd Msg
fetchList model before =
    case model.listView of
        TL.All ->
            W.fetchAll model.config before (GotAll (Since.now model.since))

        TL.Archived ->
            W.fetchArchived model.config before (GotArchived (Since.now model.since))

        TL.Open ->
            W.fetchThreads model.config before (GotListing (Since.now model.since))


{-| The list's first page once more, newer than any asked before it.
-}
relist : Model -> ( Model, Cmd Msg, Out )
relist model =
    let
        next =
            { model | since = Since.ask model.since }
    in
    ( next, fetchList next Nothing, NoOut )


{-| A thread back from the archive: asked again for the open list, which may
have it pages away; where every thread shows, its row is there (and is
an open thread's again); among the archived alone it has left.
-}
backInList : Model -> ( Model, Cmd Msg, Out )
backInList model =
    case model.listView of
        TL.Open ->
            relist model

        TL.All ->
            ( model, Cmd.none, NoOut )

        TL.Archived ->
            ( model, Cmd.none, NoOut )


{-| A thread archived (or its record rewritten): where archived ones
show, the list is asked again, for the row and the record it draws from.
-}
intoArchive : Model -> ( Model, Cmd Msg, Out )
intoArchive model =
    case model.listView of
        TL.Open ->
            ( model, Cmd.none, NoOut )

        TL.All ->
            relist model

        TL.Archived ->
            relist model


{-| Heard live, or done here: newer than any read already on its way.
-}
changed : List Since.Fact -> Model -> Model
changed what model =
    { model | since = Since.heard what model.since }


{-| Someone's photo is another now, or none: everywhere this page shows them.
-}
photoNow : String -> Maybe Int -> Model -> Model
photoNow id version model =
    let
        next =
            { model | since = Since.photo id version model.since }
    in
    { next | people = Since.people (Since.now model.since) next.since model.people }


{-| The reader's own photo as this page has it, for the shell's account
button: what was heard live and what was read here, in their right order.
Nothing while the people have not been read.
-}
ownPhoto : Model -> Maybe ( String, Maybe Int )
ownPhoto model =
    model.people
        |> List.filter (\p -> p.id == model.me)
        |> List.head
        |> Maybe.map (\p -> ( p.id, p.photo ))


{-| What a save (or a removal) of the reader's photo sent now carries, and the
answer to one: theirs is `version` now, unless one was heard live since it
was sent.
-}
photoAsk : Model -> Config.Asked
photoAsk model =
    { visit = model.config.visit, at = Since.now model.since }


photoIs : Config.Asked -> String -> Maybe Int -> Model -> Model
photoIs asked id version model =
    if asked.visit == model.config.visit && Since.newer asked.at (Since.Photo id) model.since then
        model

    else
        photoNow id version model


{-| Whether the reader's own picture has the dot: while this page is one the
server counts.
-}
ownOnline : Model -> Bool
ownOnline model =
    Online.is model.me model.online == Just True


{-| The reader's own time zone as the account has it, once the people are read.
-}
ownZone : Model -> Maybe (Maybe String)
ownZone model =
    model.people |> List.filter (\p -> p.id == model.me) |> List.head |> Maybe.map .zone


{-| Someone as they are shown now, wherever that is: by what the page has
heard of everyone here, else by what the place itself read of them (someone
no longer here has no photo, and is not online).
-}
faces : Model -> Person.Faces
faces model known =
    let
        here =
            List.filter (\p -> p.id == known.id) model.people |> List.head
    in
    { id = known.id
    , name = here |> Maybe.map .name |> Maybe.withDefault known.name
    , src =
        here
            |> Maybe.map .photo
            |> Maybe.withDefault known.photo
            |> Maybe.map (\version -> model.config.apiBase ++ "/people/" ++ known.id ++ "/photo/" ++ String.fromInt version)
    , online = here /= Nothing && Online.is known.id model.online == Just True
    }


{-| The reader's role as a read has it, unless it changed since.
-}
roleOf : Int -> String -> Model -> String
roleOf at read model =
    if Since.newer at Since.Role model.since then
        model.role

    else
        read


{-| A thread archived or back, as the list shows it: where the view
shows it still, its row stays (an archived thread's, or an open one's);
else it leaves.
-}
archivedRow : Int -> Bool -> Model -> List Thread
archivedRow threadId archived model =
    if not (TL.keeps model.listView archived) then
        List.filter (\t -> t.id /= threadId) model.threads

    else
        List.map
            (\t ->
                if t.id == threadId then
                    { t | archived = archived }

                else
                    t
            )
            model.threads


{-| Every image of the open thread in order, a message's and a card's
alike, each with its caption for the viewer: who and when, and the
message's first line (a card's title).
-}
shownImages : Model -> List Viewer.Shown
shownImages model =
    case model.current of
        Just o ->
            o.messages
                |> List.concatMap
                    (\m ->
                        let
                            who =
                                case m.author of
                                    Agent a ->
                                        Actor.sentence (Actor.agentName model.config a)

                                    Person p ->
                                        if p.id == model.me then
                                            "You"

                                        else
                                            nameNow model p

                            words =
                                case m.card of
                                    Just c ->
                                        c.title

                                    Nothing ->
                                        m.body |> String.lines |> List.head |> Maybe.withDefault "" |> String.left 120
                        in
                        let
                            caption =
                                who ++ " · " ++ ago model.zone model.now m.at

                            gridAt img =
                                m.grid
                                    |> Maybe.andThen
                                        (\g ->
                                            g.cells
                                                |> List.filter (\c -> c.imageId == img.id)
                                                |> List.head
                                                |> Maybe.map (\c -> { messageId = m.id, variants = g.variants, pages = g.pages, cells = g.cells, ask = g.ask, variant = c.variant, page = c.page })
                                        )

                            -- A grid's images in reading order: page by page, each page's variants.
                            inOrder =
                                case m.grid of
                                    Just g ->
                                        g.cells
                                            |> List.sortBy (\c -> ( c.page, c.variant ))
                                            |> List.filterMap (\c -> List.filter (\i -> i.id == c.imageId) m.images |> List.head)

                                    Nothing ->
                                        m.images
                        in
                        List.map (\img -> { image = img, who = caption, words = words, grid = gridAt img }) inOrder
                    )

        Nothing ->
            []


{-| The reader's draft of a review of the grid on message `gridId`.
-}
reviewDraft : Int -> Model -> Review.Draft
reviewDraft gridId model =
    Dict.get gridId model.reviewDrafts |> Maybe.withDefault Review.empty |> Review.unpicked (reviewAsk gridId model)


{-| What the grid on message `gridId` asks: a pick, unless it is on the
page and says look.
-}
reviewAsk : Int -> Model -> W.Ask
reviewAsk gridId model =
    reviewGrid gridId model |> Maybe.map .ask |> Maybe.withDefault W.AsksPick


{-| The grid on message `gridId` of the open thread, if it is on the page.
-}
reviewGrid : Int -> Model -> Maybe W.Grid
reviewGrid gridId model =
    model.current
        |> Maybe.map .messages
        |> Maybe.withDefault []
        |> List.filter (\m -> m.id == gridId)
        |> List.head
        |> Maybe.andThen .grid


{-| Whether the reader may review here: anyone the page knows the
account of (a review is a member's message).
-}
reviewing : Model -> Bool
reviewing model =
    model.me /= ""


{-| The grid cell the viewer is on, where the reader may review it: its
grid and its image.
-}
viewerCell : Model -> Maybe ( Viewer.GridAt, Int )
viewerCell model =
    if reviewing model then
        model.viewer
            |> Maybe.andThen
                (\imageId ->
                    shownImages model
                        |> List.filter (\s -> s.image.id == imageId)
                        |> List.head
                        |> Maybe.andThen .grid
                        |> Maybe.map (\g -> ( g, imageId ))
                )

    else
        Nothing


{-| The cell the viewer is on, where the reader may pick it: a grid that
asks only for a look has none.
-}
viewerPick : Model -> Maybe ( Viewer.GridAt, Int )
viewerPick model =
    viewerCell model
        |> Maybe.andThen
            (\( g, imageId ) ->
                if g.ask == W.AsksPick then
                    Just ( g, imageId )

                else
                    Nothing
            )


{-| A draft kept in this browser as it is now: forgotten once it holds
nothing.
-}
stashReview : String -> Int -> Review.Draft -> Cmd Msg
stashReview me gridId draft =
    if me == "" then
        Cmd.none

    else
        workspaceStash
            { key = Review.stashKey me gridId
            , value =
                if Review.isBlank draft then
                    ""

                else
                    Review.encodeDraft draft
            }


{-| The image the viewer is on, as the thread holds it.
-}
viewerOn : Model -> Maybe Viewer.Shown
viewerOn model =
    model.viewer
        |> Maybe.andThen (\imageId -> shownImages model |> List.filter (\s -> s.image.id == imageId) |> List.head)


{-| The open image is a grid's cell (Up and Down move down its pages).
-}
viewerOnGrid : Model -> Bool
viewerOnGrid model =
    (viewerOn model |> Maybe.andThen .grid) /= Nothing


{-| How the open image is drawn (`Viewer.look`: its mode, and whether
there is another), as the view decides it; Nothing for one that did not
load, which has neither.
-}
viewerLook : Model -> Maybe Viewer.Look
viewerLook model =
    viewerOn model
        |> Maybe.andThen
            (\s ->
                if Set.member s.image.id model.viewerFailed then
                    Nothing

                else
                    Viewer.look model.viewerStages (viewerCell model /= Nothing) model.viewerChosen s.image
                        |> Viewer.whileNoting (notingCompact model)
            )


{-| The cell's note is being written on a phone: the dock is the note
alone, and the image is at its full width over it.
-}
notingCompact : Model -> Bool
notingCompact model =
    (model.reviewNoting |> Maybe.map .compact) == Just True


{-| The viewer is on screen: an image open that the thread holds. Its
keys listen only then.
-}
viewerShown : Model -> Bool
viewerShown model =
    case model.viewer of
        Just imageId ->
            Viewer.indexOf imageId (shownImages model) /= Nothing

        Nothing ->
            False


{-| The viewer closes: the focus goes back to the open image's thumbnail
(or to the control that opened it: a review's row or line), and (unless
the browser's Back already did) its history entry goes. A review's tray
closes with it; its draft stays.
-}
closeViewer : Bool -> Model -> ( Model, Cmd Msg, Out )
closeViewer goBack model =
    case model.viewer of
        Just imageId ->
            ( { model | viewer = Nothing, reviewTray = False, reviewNoting = Nothing, viewerMap = False, viewerFrom = Nothing }
            , Cmd.batch
                [ if goBack then
                    workspaceViewer "close"

                  else
                    Cmd.none
                , workspaceFocus (model.viewerFrom |> Maybe.withDefault ("av-thumb-" ++ String.fromInt imageId))
                ]
            , NoOut
            )

        Nothing ->
            ( model, Cmd.none, NoOut )


{-| A new thread left unsent: its images (a camera's picture too) and
where it was taken are thrown away; its words are kept on the device for
the next new thread (`draftFollows`).
-}
leaveComposer : Model -> Model
leaveComposer model =
    if model.composing then
        { model | composing = False, attachments = [], context = Nothing, notice = Nothing }

    else
        model


{-| The first page, again or for the first time: once further pages are
in, it is merged into them (and the cursor kept).
-}
landList : Int -> W.Listing -> Model -> ( Model, Cmd Msg, Out )
landList at listing model =
    case Since.landed at listing.threads model.since of
        Just since ->
            let
                next =
                    listed at listing { model | since = since }

                new t =
                    not (List.any (\h -> h.id == t.id) model.threads)
            in
            if List.any (\t -> new t && Since.missed at since t.id) next.threads then
                relist next

            else
                ( next, Cmd.none, NoOut )

        Nothing ->
            -- One asked after it has landed.
            ( model, Cmd.none, NoOut )


listed : Int -> W.Listing -> Model -> Model
listed at listing model =
    let
        fresh =
            Since.rows { at = at, keep = TL.keeps model.listView, whole = listing.more == Nothing } model.since model.threads listing.threads |> List.map seen

        -- The thread on the screen: the page knows what of it is read.
        seen t =
            if Just t.id == Maybe.map (.thread >> .id) model.current then
                { t | unread = unreadHere model |> Maybe.withDefault t.unread }

            else
                t
    in
    { model
        | listLoad = Ready
        , records = Dict.union (Dict.fromList listing.records) model.records
        , role = roleOf at listing.role model
        , me = listing.me
        , shortcuts = listing.shortcuts
        , people =
            if listing.people == [] then
                model.people

            else
                Since.people at model.since listing.people
        , threads =
            if model.listPaged then
                -- Pins all come on the first page (either list): one not
                -- on it any more has been answered.
                model.threads
                    |> List.filter (\t -> not t.needsYou && (not t.pinned || Since.newer at (Since.Pinned t.id) model.since))
                    |> (\kept -> List.foldl upsertListed kept fresh)
                    |> ordered

            else if Since.quiet at model.since then
                -- Nothing since: the server's order.
                fresh

            else
                ordered fresh
        , listMore =
            if model.listPaged then
                model.listMore

            else
                listing.more
    }


{-| The quiet lines of a read (a doc's changes, an agent's searches), after
those held that it does not have.
-}
withOlder : List { e | id : Int } -> List { e | id : Int } -> List { e | id : Int }
withOlder found held =
    List.filter (\e -> not (List.any (\n -> n.id == e.id) found)) held ++ found


{-| The open thread, if this is the answer it waits for: one asked in another
thread, or before it was read again, is not.
-}
waitedFor : (Open -> Maybe Int) -> Int -> Open -> Maybe Open
waitedFor asked at o =
    if asked o == Just at then
        Just o

    else
        Nothing


{-| The messages here that are older than `before`, read again: a page, and
from its answer the next (`GotAgain`). The only one under way.
-}
readAgain : Int -> Model -> ( Model, Cmd Msg )
readAgain before model =
    case model.current of
        Just o ->
            if List.any (\m -> m.id < before) o.messages then
                let
                    since =
                        Since.ask model.since
                in
                ( { model | since = since, current = Just { o | again = Just (Since.now since) } }
                , W.fetchThread model.config o.thread.id (Just before) (GotAgain (Since.now since) before)
                )

            else
                ( { model | current = Just { o | again = Nothing } }, Cmd.none )

        Nothing ->
            ( model, Cmd.none )


refetch : Model -> Cmd Msg
refetch model =
    case model.selected of
        Just t ->
            W.fetchThread model.config t Nothing (GotThread (Since.now model.since))

        Nothing ->
            Cmd.none


{-| A read of the list refused. One asked since the page was told that who is
here changed is answered as after `left`, which may come after it: not here
any more, it was the reader who left.
-}
listRefused : Int -> Api.Error -> Model -> ( Model, Cmd Msg, Out )
listRefused at err model =
    let
        toldFirst =
            model.membersAsked |> Maybe.map (\asked -> at >= asked) |> Maybe.withDefault False
    in
    if toldFirst && Api.errorCode err == "not_found" then
        refused err { model | leaving = True }

    else
        refused err { model | listLoad = Failed }


refused : Api.Error -> Model -> ( Model, Cmd Msg, Out )
refused err model =
    if Api.errorCode err == "not_found" && model.leaving then
        ( { model | listLoad = Missing, threadLoad = Missing }, Cmd.none, Gone )

    else if Api.errorCode err == "not_found" then
        ( { model | listLoad = Missing, threadLoad = Missing }, Cmd.none, NotFound )

    else
        ( model, Cmd.none, NoOut )


{-| What is read of the open thread now, and where its pane goes
(`Workspace.Reading` decides).
-}
reading : Reading.What -> Model -> ( Model, Cmd Msg )
reading =
    readingAt identity


{-| As `reading`, with where the pane goes passed through `place` (an
archived thread opens at its head: `Archive.opensAt`).
-}
readingAt : (Maybe String -> Maybe String) -> Reading.What -> Model -> ( Model, Cmd Msg )
readingAt place what model =
    let
        { pane, scroll, mark } =
            Reading.step what model

        -- A thread opened from the Search Desk is at the message found
        -- (`seek`), so landing does not take its pane to the newest.
        found to =
            if to == Just "bottom" && (model.finding |> Maybe.andThen .message) /= Nothing && Maybe.map .thread model.finding == model.selected then
                Nothing

            else
                to
    in
    ( rowRead (mark || (model.below > 0 && pane.below == 0 && not pane.unseen)) pane
    , Cmd.batch
        [ place scroll |> found |> Maybe.map workspaceScroll |> Maybe.withDefault Cmd.none
        , if mark then
            markNewest pane

          else
            Cmd.none
        ]
    )


{-| The open thread's row says what of it is unread. `read`: all of it was
read just now, also what a list on its way may count.
-}
rowRead : Bool -> Model -> Model
rowRead read model =
    case model.current of
        Just o ->
            { model
                | since =
                    if read then
                        Since.read o.thread.id model.since

                    else
                        model.since
                , threads =
                    List.map
                        (\t ->
                            if t.id == o.thread.id then
                                { t | unread = unreadHere model |> Maybe.withDefault t.unread }

                            else
                                t
                        )
                        model.threads
            }

        Nothing ->
            model


{-| How many of the open thread are unread: those counted under the pane.
Nothing where some are that were not counted (`unseen`).
-}
unreadHere : Model -> Maybe Int
unreadHere model =
    if model.unseen && model.below == 0 then
        Nothing

    else
        Just model.below


{-| What is counted as new to the reader: others' words, and no card's answer.
-}
isNews : String -> Message -> Bool
isNews me message =
    message.kind
        /= "answer"
        && (case message.author of
                Person p ->
                    p.id /= me

                Agent _ ->
                    True
           )


{-| Mark the open thread read up to its newest message.
-}
markNewest : Model -> Cmd Msg
markNewest model =
    case model.current |> Maybe.andThen (\o -> List.reverse o.messages |> List.head) of
        Just newest ->
            W.markRead model.config newest.threadId newest.id Marked

        Nothing ->
            Cmd.none


{-| A chip's words, sent as they are: the draft and its images stay.
-}
sendOnly : String -> Model -> ( Model, Cmd Msg, Out )
sendOnly words model =
    let
        ( sent, cmd, out ) =
            send words { model | attachments = [], context = Nothing }
    in
    ( { sent | draft = model.draft, attachments = model.attachments, context = model.context }, cmd, out )


{-| What a send carries: the words, then the camera's line under them
(alone when there are no words).
-}
outgoing : String -> Maybe String -> String
outgoing words context =
    case ( String.trim words, context ) of
        ( "", Just line ) ->
            line

        ( said, Just line ) ->
            said ++ "\n\n" ++ line

        ( said, Nothing ) ->
            said


send : String -> Model -> ( Model, Cmd Msg, Out )
send words model =
    let
        text =
            outgoing words model.context

        files =
            List.map .file model.attachments
    in
    if String.trim words == "" && files == [] then
        ( model, Cmd.none, NoOut )

    else
        let
            ref =
                Composer.ref { tab = model.config.tab, n = model.nextRef, now = model.now }

            pending =
                { ref = ref, text = text, files = files, urls = List.map .url model.attachments, failed = False, at = model.now, thread = model.selected, tries = 0 }

            mine =
                own (Maybe.withDefault 0 model.selected) model
        in
        ( { mine
            | pending = model.pending ++ [ pending ]
            , nextRef = model.nextRef + 1
            , draft = ""
            , attachments = []
            , notice = Nothing
            , context = Nothing
            , below = 0
            , typedAt = 0
            , mentionShut = False
          }
        , Cmd.batch
            [ W.post model.config model.selected { text = text, ref = ref, files = files } (Sent ref)
            , workspaceScroll "smooth"

            -- The caret stays in the box, so a phone's keyboard stays up.
            , if Composer.refocus model.seen then
                workspaceFocus "av-input"

              else
                Cmd.none
            ]
        , NoOut
        )


attach : List File -> Model -> ( Model, Cmd Msg, Out )
attach files model =
    let
        room =
            4 - List.length model.attachments

        images =
            files
                |> List.filter (\f -> List.member (File.mime f) [ "image/png", "image/jpeg", "image/webp", "image/gif" ])

        taken =
            List.take room images

        notice =
            if List.length images > room then
                Just "Up to 4 images."

            else if List.length images < List.length files then
                Just "PNG, JPEG, WebP or GIF only."

            else if List.any (\f -> File.size f > 6000000) taken then
                Just "Each image is 6 MB at most."

            else
                Nothing

        fits =
            List.filter (\f -> File.size f <= 6000000) taken
    in
    ( { model | attachments = model.attachments ++ List.map (\f -> { file = f, url = "" }) fits, notice = notice, dragging = False }
    , Cmd.batch
        (workspaceFocus "av-input"
            :: List.map (\f -> Task.perform (Previewed f) (File.toUrl f)) fits
        )
    , NoOut
    )


{-| A thread a send answered with: to the top, keeping what only the list
knows (the unread count, the pin, the preview until the lobby's line
brings the new one).
-}
upsertThread : Thread -> List Thread -> List Thread
upsertThread thread threads =
    let
        kept =
            List.filter (\t -> t.id /= thread.id) threads

        old =
            List.filter (\t -> t.id == thread.id) threads |> List.head
    in
    ordered
        ({ thread
            | unread = Maybe.map .unread old |> Maybe.withDefault 0
            , needsYou = Maybe.map .needsYou old |> Maybe.withDefault False
            , messages = Maybe.map .messages old |> Maybe.withDefault thread.messages
            , releases = Maybe.map .releases old |> Maybe.withDefault thread.releases
            , participants = Maybe.map .participants old |> Maybe.withDefault thread.participants
            , preview =
                case thread.preview of
                    Just p ->
                        Just p

                    Nothing ->
                        Maybe.andThen .preview old
         }
            :: kept
        )


{-| A listed thread, fresh from the server, in place of the one held.
-}
upsertListed : Thread -> List Thread -> List Thread
upsertListed thread threads =
    thread :: List.filter (\t -> t.id /= thread.id) threads


{-| The list's order, the server's: a card waiting for an owner first,
then the newest activity.
-}
ordered : List Thread -> List Thread
ordered threads =
    List.sortWith
        (\a b ->
            case ( ( a.pinned, a.needsYou ), ( b.pinned, b.needsYou ) ) of
                ( ( True, _ ), ( False, _ ) ) ->
                    LT

                ( ( False, _ ), ( True, _ ) ) ->
                    GT

                ( ( _, True ), ( _, False ) ) ->
                    LT

                ( ( _, False ), ( _, True ) ) ->
                    GT

                _ ->
                    case compare b.lastMessageMs a.lastMessageMs of
                        EQ ->
                            compare b.id a.id

                        o ->
                            o
        )
        threads


retitle : Int -> String -> Model -> Model
retitle id newTitle model =
    { model
        | threads =
            List.map
                (\t ->
                    if t.id == id then
                        { t | title = newTitle }

                    else
                        t
                )
                model.threads
        , refThreads =
            List.map
                (\t ->
                    if t.id == id then
                        { t | title = newTitle }

                    else
                        t
                )
                model.refThreads
        , current =
            Maybe.map
                (\o ->
                    if o.thread.id == id then
                        let
                            t =
                                o.thread
                        in
                        { o | thread = { t | title = newTitle } }

                    else
                        o
                )
                model.current
    }
        |> changed [ Since.Title id ]


{-| A referenced thread's title as this page knows it now (a rename heard
live), else as the server resolved it.
-}
liveTitle : Model -> W.ThreadRef -> String
liveTitle model ref =
    (Maybe.map .thread model.current |> Maybe.map List.singleton |> Maybe.withDefault [])
        ++ model.threads
        ++ model.refThreads
        |> List.filter (\t -> t.id == ref.id)
        |> List.head
        |> Maybe.map .title
        |> Maybe.withDefault ref.title


{-| A message into the open thread, once (by id), in order.
-}
addMessage : Message -> Model -> Model
addMessage message model =
    case model.current of
        Just o ->
            if o.thread.id /= message.threadId || List.any (\m -> m.id == message.id) o.messages then
                model

            else
                { model
                    | current = Just { o | messages = o.messages ++ [ message ] }
                    , arrived = Set.insert message.id model.arrived
                    , pending =
                        case message.clientRef of
                            Just ref ->
                                List.filter (\p -> p.ref /= ref) model.pending

                            Nothing ->
                                model.pending
                }

        Nothing ->
            model


replaceMessage : Message -> Model -> Model
replaceMessage message model =
    { model
        | current =
            Maybe.map
                (\o ->
                    { o
                        | messages =
                            List.map
                                (\m ->
                                    if m.id == message.id then
                                        message

                                    else
                                        m
                                )
                                o.messages
                    }
                )
                model.current
    }
        |> changed [ Since.Words message.id ]


{-| A form's draft this browser kept, read back: taken unless one is
already here.
-}
stashedForm : String -> String -> Model -> ( Model, Cmd Msg, Out )
stashedForm key kept model =
    case
        if String.startsWith ("av-form-" ++ model.me ++ "-") key then
            String.toInt (String.dropLeft (String.length ("av-form-" ++ model.me ++ "-")) key)

        else
            Nothing
    of
        Just formId ->
            case ( Dict.get formId model.formDrafts, Form.decodeDraft kept ) of
                ( Nothing, Just draft ) ->
                    ( { model | formDrafts = Dict.insert formId draft model.formDrafts }, Cmd.none, NoOut )

                _ ->
                    ( model, Cmd.none, NoOut )

        Nothing ->
            ( model, Cmd.none, NoOut )


incoming : D.Value -> Model -> ( Model, Cmd Msg, Out )
incoming value model =
    case D.decodeValue (D.map2 Tuple.pair (D.field "type" D.string) (D.field "payload" D.value)) value of
        -- The page's keys (`workspace.js`): "search" is `/` (when nothing
        -- is being typed) and Cmd or Ctrl-K (always): the Search Desk, its
        -- box focused, the last search still in it. "next" is J beside a
        -- thread's search strip: the next result.
        Ok ( "key", payload ) ->
            case D.decodeValue D.string payload of
                Ok "search" ->
                    if viewerShown model then
                        -- The photo viewer is over everything: the key is
                        -- not the page's while it is up.
                        ( model, Cmd.none, NoOut )

                    else if model.desk.on then
                        ( model, workspaceFocus "av-desk-q", NoOut )

                    else
                        ( model, Cmd.none, Go (pathTo model (Route.Search "")) )

                Ok "next" ->
                    if model.desk.on || viewerShown model then
                        ( model, Cmd.none, NoOut )

                    else
                        update FindNext model

                _ ->
                    ( model, Cmd.none, NoOut )

        -- A paste the page made into pictures it takes (`workspace_camera.js`:
        -- a Mac's TIFF, Photos' HEIC, an <img> in copied HTML, redrawn as
        -- PNG): attached as a picked file is.
        Ok ( "pasted", payload ) ->
            case D.decodeValue (D.list File.decoder) payload of
                Ok (f :: more) ->
                    attach (f :: more) model

                _ ->
                    ( model, Cmd.none, NoOut )

        -- A grid's review kept in this browser changed in another tab
        -- (the window's `storage` event). With the viewer shut on that
        -- grid, this tab follows: the draft as it is kept now, or none
        -- (sent or discarded there). With it open, what is being written
        -- here is never replaced: only if the kept copy is gone does the
        -- draft take a fresh id and say so (`Review.goneElsewhere`).
        Ok ( "stash_changed", payload ) ->
            case D.decodeValue (D.map2 Tuple.pair (D.field "key" D.string) (D.field "value" (D.nullable D.string))) payload of
                Ok ( key, kept ) ->
                    case ( Composer.placeOf model.config key, Review.stashGrid model.me key ) of
                        -- A thread's kept words went away in another tab
                        -- (sent there, or taken out): a box never typed in
                        -- here empties, down to any unanswered words put
                        -- back in it; nothing else is ever followed, and
                        -- nothing is written (`Composer.follows`).
                        ( Just at, _ ) ->
                            ( if Composer.follows { touched = Set.member at model.touched, new = kept } then
                                boxPut at (Composer.box { unsent = Dict.get at model.left |> Maybe.withDefault [] |> List.map .words, draft = "" }) model

                              else
                                model
                            , Cmd.none
                            , NoOut
                            )

                        ( Nothing, Just gridId ) ->
                            let
                                onScreen =
                                    viewerCell model |> Maybe.map (\( g, _ ) -> g.messageId == gridId) |> Maybe.withDefault False

                                here =
                                    Dict.get gridId model.reviewDrafts
                            in
                            if not onScreen then
                                ( { model
                                    | reviewDrafts =
                                        case kept |> Maybe.andThen Review.decodeDraft of
                                            Just draft ->
                                                Dict.insert gridId draft model.reviewDrafts

                                            Nothing ->
                                                Dict.remove gridId model.reviewDrafts
                                    , reviewIds = Dict.remove gridId model.reviewIds
                                  }
                                , Cmd.none
                                , NoOut
                                )

                            else
                                case ( kept, here ) of
                                    ( Nothing, Just draft ) ->
                                        if draft.sending || Review.isBlank draft then
                                            ( model, Cmd.none, NoOut )

                                        else
                                            let
                                                named =
                                                    Review.goneElsewhere (reviewAsk gridId model) draft
                                            in
                                            ( { model | reviewDrafts = Dict.insert gridId named model.reviewDrafts, reviewIds = Dict.remove gridId model.reviewIds }
                                            , Cmd.batch [ stashReview model.me gridId named, workspaceUnstash (Review.stashKey model.me gridId) ]
                                            , NoOut
                                            )

                                    _ ->
                                        ( model, Cmd.none, NoOut )

                        ( Nothing, Nothing ) ->
                            -- A doc's draft went from the device in another
                            -- tab (saved there, or discarded): an editor
                            -- showing it and not typed in here reads the
                            -- saved doc again. Nothing is written.
                            case ( DocDraft.docOf model.config key, kept ) of
                                ( Just doc, Nothing ) ->
                                    update (DocsMsg (Docs.KeptGone doc)) model

                                _ ->
                                    ( model, Cmd.none, NoOut )

                _ ->
                    ( model, Cmd.none, NoOut )

        -- A form half-answered, or a grid's review half-written, in this
        -- browser before, asked back.
        -- The device's word on a doc's draft written: kept, or not.
        Ok ( "stash_wrote", payload ) ->
            case D.decodeValue (D.map2 Tuple.pair (D.field "key" D.string) (D.field "ok" D.bool)) payload of
                Ok ( key, ok ) ->
                    case DocDraft.docOf model.config key of
                        Just doc ->
                            update (DocsMsg (Docs.Wrote doc ok)) model

                        Nothing ->
                            ( model, Cmd.none, NoOut )

                Err _ ->
                    ( model, Cmd.none, NoOut )

        Ok ( "stash", payload ) ->
            case
                D.decodeValue
                    (D.map3 (\key kept fresh -> { key = key, value = kept, fresh = fresh })
                        (D.field "key" D.string)
                        (D.field "value" (D.nullable D.string))
                        (D.oneOf [ D.field "fresh" D.string, D.succeed "" ])
                    )
                    payload
            of
                Ok stashed ->
                    if DocDraft.docOf model.config stashed.key /= Nothing then
                        -- A doc's draft, asked as its editor opened.
                        case DocDraft.docOf model.config stashed.key of
                            Just doc ->
                                update (DocsMsg (Docs.Kept doc stashed.value)) model

                            Nothing ->
                                ( model, Cmd.none, NoOut )

                    else if Composer.placeOf model.config stashed.key /= Nothing then
                        -- The words kept for a place, asked the first time
                        -- it is opened: taken by a box never typed in, after
                        -- whatever it already holds (`Composer.took`).
                        ( case Composer.placeOf model.config stashed.key of
                            Just at ->
                                if Composer.takes { touched = Set.member at model.touched, kept = stashed.value } then
                                    boxPut at (Composer.took { box = boxAt at model, kept = Composer.read stashed.value }) model

                                else
                                    model

                            Nothing ->
                                model
                        , Cmd.none
                        , NoOut
                        )

                    else if Composer.unsentPlace model.config stashed.key /= Nothing then
                        -- A place's unanswered words, asked once when the
                        -- page starts: back in its box, before its words.
                        -- (Never in a tab already open: a failed message
                        -- there has its Retry, in the tab that sent it.)
                        ( case ( Composer.unsentPlace model.config stashed.key, Composer.decodeUnsent stashed.value ) of
                            ( Just at, first :: rest ) ->
                                if Set.member at model.touched || Dict.member at model.left || List.any (\p -> Maybe.withDefault 0 p.thread == at) model.pending then
                                    model

                                else
                                    boxPut at
                                        (Composer.box { unsent = List.map .words (first :: rest), draft = boxAt at model })
                                        { model | left = Dict.insert at (first :: rest) model.left }

                            _ ->
                                model
                        , Cmd.none
                        , NoOut
                        )

                    else if stashed.key == Desk.recentsKey model.config then
                        ( { model | desk = Desk.recents stashed.value model.desk }, Cmd.none, NoOut )

                    else
                        case Review.stashGrid model.me stashed.key of
                            Just gridId ->
                                let
                                    -- With every answer about a grid's kept
                                    -- draft, an id for its next one.
                                    withFresh =
                                        if Review.validId stashed.fresh then
                                            { model | reviewIds = Dict.insert gridId stashed.fresh model.reviewIds }

                                        else
                                            model
                                in
                                case ( Dict.get gridId model.reviewDrafts, stashed.value |> Maybe.andThen Review.decodeDraft ) of
                                    -- A draft already here (written since the
                                    -- page asked) is the newer one; one still
                                    -- without an id takes this answer's.
                                    ( Just here, _ ) ->
                                        if here.id == "" && Review.validId stashed.fresh then
                                            let
                                                named =
                                                    Review.withId stashed.fresh here
                                            in
                                            ( { withFresh | reviewDrafts = Dict.insert gridId named model.reviewDrafts }, stashReview model.me gridId named, NoOut )

                                        else
                                            ( withFresh, Cmd.none, NoOut )

                                    ( Nothing, Just kept ) ->
                                        let
                                            -- As this grid reads it: one that
                                            -- asks only for a look keeps no
                                            -- pick, so a kept copy with picks
                                            -- is written back without them,
                                            -- and one of picks alone is
                                            -- forgotten (`stashReview`).
                                            draft =
                                                Review.unpicked (reviewAsk gridId model) kept
                                        in
                                        ( { withFresh
                                            | reviewDrafts =
                                                if Review.isBlank draft then
                                                    model.reviewDrafts

                                                else
                                                    Dict.insert gridId (Review.withId stashed.fresh draft) model.reviewDrafts
                                          }
                                        , if draft == kept then
                                            Cmd.none

                                          else
                                            stashReview model.me gridId draft
                                        , NoOut
                                        )

                                    ( Nothing, Nothing ) ->
                                        ( withFresh, Cmd.none, NoOut )

                            Nothing ->
                                case stashed.value of
                                    Just kept ->
                                        stashedForm stashed.key kept model

                                    Nothing ->
                                        ( model, Cmd.none, NoOut )

                _ ->
                    ( model, Cmd.none, NoOut )

        -- A doc's change in the open thread: its quiet line, new or folded.
        Ok ( "doc_event", payload ) ->
            case ( D.decodeValue W.docEventDecoder payload, model.current ) of
                ( Ok e, Just o ) ->
                    if o.thread.id /= e.threadId then
                        ( model, Cmd.none, NoOut )

                    else
                        ( { model | current = Just { o | docEvents = List.filter (\x -> x.id /= e.id) o.docEvents ++ [ e ] } }
                        , if Reading.follows model then
                            workspaceScroll "smooth"

                          else
                            Cmd.none
                        , NoOut
                        )

                _ ->
                    ( model, Cmd.none, NoOut )

        -- An agent's search for the open thread: its quiet line, alone or
        -- folded into the one before. The reader is not moved: it is no
        -- message.
        Ok ( "search_event", payload ) ->
            case ( D.decodeValue SearchLines.decoder payload, model.current ) of
                ( Ok s, Just o ) ->
                    if o.thread.id /= s.threadId then
                        ( model, Cmd.none, NoOut )

                    else
                        ( { model | current = Just { o | searches = List.filter (\x -> x.id /= s.id) o.searches ++ [ s ] } }
                        , if Reading.follows model then
                            workspaceScroll "smooth"

                          else
                            Cmd.none
                        , NoOut
                        )

                _ ->
                    ( model, Cmd.none, NoOut )

        Ok ( "message", payload ) ->
            case D.decodeValue W.messageDecoder payload of
                Ok message ->
                    let
                        mine =
                            case message.author of
                                Person p ->
                                    p.id == model.me

                                Agent _ ->
                                    False

                        -- The thread itself still on its way: its answer
                        -- may be from before this, and is asked for again.
                        before =
                            if model.current == Nothing then
                                changed [ Since.Written message.threadId ] model

                            else
                                model

                        -- Their words landed: their dots go at once.
                        added =
                            addMessage message
                                { before
                                    | typing =
                                        case message.author of
                                            Person p ->
                                                List.filter (\t -> t.id /= p.id) model.typing

                                            Agent _ ->
                                                model.typing
                                }

                        -- Read with the thread before its line came.
                        here =
                            model.current |> Maybe.map (.messages >> List.any (\m -> m.id == message.id)) |> Maybe.withDefault False

                        ( next, cmd ) =
                            if here && not mine then
                                ( added, Cmd.none )

                            else
                                reading (Reading.Came { mine = mine, quiet = message.kind == "answer" }) added
                    in
                    ( next, cmd, NoOut )

                Err _ ->
                    ( model, Cmd.none, NoOut )

        -- Where the mouse is (`assets/js/person/hover.js`). A pinned card
        -- is nobody's to swap or close by pointing.
        Ok ( "person", payload ) ->
            case ( model.card, D.decodeValue PersonHover.decoder payload ) of
                ( Nothing, Ok said ) ->
                    let
                        ( hover, wait ) =
                            PersonHover.heard said model.hover
                    in
                    ( { model | hover = hover }
                    , wait
                        |> Maybe.map (\w -> Process.sleep w.after |> Task.perform (\_ -> HoverDue w.turn))
                        |> Maybe.withDefault Cmd.none
                    , NoOut
                    )

                _ ->
                    ( model, Cmd.none, NoOut )

        Ok ( "card", payload ) ->
            case D.decodeValue W.messageDecoder payload of
                Ok card ->
                    ( replaceMessage card model, Cmd.none, NoOut )

                Err _ ->
                    ( model, Cmd.none, NoOut )

        -- The open thread's record as it is now: archived (by a card's
        -- tap or the bar's button), opened again, or rewritten.
        Ok ( "record", payload ) ->
            case D.decodeValue W.recordEventDecoder payload of
                Ok e ->
                    ( setRecord e.threadId e.record model, Cmd.none, NoOut )

                Err _ ->
                    ( model, Cmd.none, NoOut )

        Ok ( "status", payload ) ->
            case D.decodeValue W.statusEventDecoder payload of
                Ok { threadId, status } ->
                    ( setStatus threadId status model, Cmd.none, NoOut )

                Err _ ->
                    ( model, Cmd.none, NoOut )

        Ok ( "reactions", payload ) ->
            case D.decodeValue W.reactionsDecoder payload of
                Ok r ->
                    reactionsLanded r model

                Err _ ->
                    ( model, Cmd.none, NoOut )

        Ok ( "typing", payload ) ->
            case D.decodeValue W.typingDecoder payload of
                Ok typist ->
                    if typist.userId == model.me then
                        ( model, Cmd.none, NoOut )

                    else if typist.typing then
                        ( model, Task.perform (TypingSeen typist) Time.now, NoOut )

                    else
                        ( { model | typing = List.filter (\t -> t.id /= typist.userId) model.typing }, Cmd.none, NoOut )

                Err _ ->
                    ( model, Cmd.none, NoOut )

        Ok ( "thread", payload ) ->
            case D.decodeValue W.threadDecoder payload of
                Ok thread ->
                    ( retitle thread.id thread.title model |> reowned thread, Cmd.none, NoOut )

                Err _ ->
                    ( model, Cmd.none, NoOut )

        -- The reader's own pin, from another of their tabs (or this one).
        Ok ( "pinned", payload ) ->
            case D.decodeValue (D.map2 Tuple.pair (D.field "thread_id" D.int) (D.field "pinned" D.bool)) payload of
                Ok ( threadId, on ) ->
                    let
                        next =
                            setPinned threadId on model
                    in
                    if on && not (List.any (\t -> t.id == threadId) model.threads) then
                        -- Pinned where this list has not got it: the first page again.
                        relist next

                    else
                        ( next, Cmd.none, NoOut )

                Err _ ->
                    ( model, Cmd.none, NoOut )

        -- The same of a doc or a view.
        Ok ( "doc_pinned", payload ) ->
            case ( D.decodeValue Docs.pressDecoder payload, model.docs ) of
                ( Ok press, Just docs ) ->
                    docsTold model (Just (Docs.pinHeard (docsContext model) press docs))

                _ ->
                    ( model, Cmd.none, NoOut )

        Ok ( "activity", payload ) ->
            if D.decodeValue (D.field "kind" D.string) payload == Ok "release" then
                -- The agent wrote a deploy up: the tag and the releases
                -- again, and the list (its rows count the releases).
                relist model |> (\( next, again, _ ) -> ( next, Cmd.batch [ R.fetch model.config Nothing GotReleases, again ], NoOut ))

            else if D.decodeValue (D.field "kind" D.string) payload == Ok "status" then
                -- The agent's status on a thread the list holds: its row
                -- shows it (working, queued) without the thread open.
                case D.decodeValue W.statusEventDecoder payload of
                    Ok e ->
                        ( { model
                            | threads =
                                List.map
                                    (\t ->
                                        if t.id == e.threadId then
                                            { t | status = e.status }

                                        else
                                            t
                                    )
                                    model.threads
                          }
                        , Cmd.none
                        , NoOut
                        )

                    Err _ ->
                        ( model, Cmd.none, NoOut )

            else if D.decodeValue (D.field "kind" D.string) payload == Ok "doc" then
                -- A doc saved (docs/workspace.md, "Docs"): the doc open
                -- says a newer version exists, and a board follows.
                case D.decodeValue (D.map2 (\sl v -> { slug = sl, version = v }) (D.field "slug" D.string) (D.field "version" D.int)) payload of
                    Ok change ->
                        docsHeard (Follow.Doc change.slug change.version) { model | docs = Maybe.map (Docs.docChanged change) model.docs }

                    Err _ ->
                        ( model, Cmd.none, NoOut )

            else if D.decodeValue (D.field "kind" D.string) payload == Ok "docs" then
                -- A tag or a view written: a board goes by them.
                docsHeard Follow.Other model

            else if D.decodeValue (D.field "kind" D.string) payload == Ok "skills" then
                -- A sync landed, or someone asked for one (docs/api.md,
                -- "Skills"): Skills, when open, reads itself again. No
                -- skill's words travel here, and nothing else moves.
                case ( model.skills, D.decodeValue (D.field "event" D.string) payload ) of
                    ( Just skills, Ok event ) ->
                        let
                            ( next, cmd ) =
                                Skills.heard event skills
                        in
                        ( { model | skills = Just next }, Cmd.map SkillsMsg cmd, NoOut )

                    _ ->
                        ( model, Cmd.none, NoOut )

            else if D.decodeValue (D.field "kind" D.string) payload == Ok "logo" then
                -- An owner set or removed the workspace's logo: the bar
                -- shows it now, and an open settings panel says who.
                case D.decodeValue (D.field "logo" (D.nullable D.int)) payload of
                    Ok logo ->
                        case model.settings of
                            Just panel ->
                                let
                                    ( next, cmd ) =
                                        Settings.logoChanged panel
                                in
                                ( { model | settings = Just next }, Cmd.map SettingsMsg cmd, LogoChanged logo )

                            Nothing ->
                                ( model, Cmd.none, LogoChanged logo )

                    Err _ ->
                        ( model, Cmd.none, NoOut )

            else if D.decodeValue (D.field "kind" D.string) payload == Ok "photo" then
                -- Someone here has another photo now, or none.
                case D.decodeValue (D.map2 Tuple.pair (D.field "user_id" D.string) (D.field "photo" (D.nullable D.int))) payload of
                    Ok ( id, version ) ->
                        ( photoNow id version model, Cmd.none, NoOut )

                    Err _ ->
                        ( model, Cmd.none, NoOut )

            else if D.decodeValue (D.field "kind" D.string) payload == Ok "members" then
                -- Someone joined, left or changed role: who is here now comes
                -- with the list (whom `@` offers, whose photo is shown), and
                -- Team, when open, reads itself again.
                let
                    ( withTeam, teamCmd, _ ) =
                        refreshTeam model

                    ( next, listCmd, out ) =
                        relist withTeam
                in
                ( { next | membersAsked = Just (Since.now next.since) }, Cmd.batch [ teamCmd, listCmd ], out )

            else
                activityLine payload model

        -- Who is online: all of them as the lobby is joined, then who came
        -- and who went.
        Ok ( "online", payload ) ->
            case D.decodeValue Online.decoder payload of
                Ok line ->
                    ( { model | online = Online.heard line model.online }, Cmd.none, NoOut )

                Err _ ->
                    ( model, Cmd.none, NoOut )

        -- The reader's role here changed (any of their channels says so):
        -- what an owner alone sees comes or goes now, no reload.
        Ok ( "role", payload ) ->
            case D.decodeValue (D.field "role" D.string) payload of
                Ok role ->
                    let
                        config =
                            model.config

                        reader =
                            config.reader

                        ( withTeam, teamCmd, _ ) =
                            refreshTeam (changed [ Since.Role ] { model | role = role, config = { config | reader = { reader | role = Config.roleOf role } } })
                    in
                    ( withTeam, teamCmd, RoleChanged role )

                Err _ ->
                    ( model, Cmd.none, NoOut )

        -- The lobby closed under the page (`workspace.js`): if the next
        -- read is the unknown answer, the reader is no longer in here.
        Ok ( "left", _ ) ->
            let
                next =
                    { model | leaving = True, since = Since.ask model.since }
            in
            ( next, W.fetchThreads model.config Nothing (GotListing (Since.now next.since)), NoOut )

        -- The lobby joined, or joined again after a drop (a laptop woken):
        -- whatever was said meanwhile was said to nobody.
        Ok ( "lobby", _ ) ->
            if model.joined then
                let
                    ( next, list, _ ) =
                        relist model

                    ( told, docs, out ) =
                        docsHeard Follow.Joined next
                in
                ( told, Cmd.batch [ list, docs ], out )

            else
                docsHeard Follow.Opened { model | joined = True }

        -- As the page begins: a tab may be opened behind another.
        Ok ( "visible", payload ) ->
            looked (D.decodeValue D.bool payload /= Ok False) model

        Ok ( "joined", _ ) ->
            -- After a drop: anything missed while away. Also on the first
            -- join, even while the thread's first read is still on its way:
            -- that read may have been answered before the channel joined,
            -- and a message written between the two came on no channel.
            let
                next =
                    { model | since = Since.ask model.since, current = Maybe.map cutOff model.current }

                cutOff o =
                    if o.sure == Nothing then
                        { o | sure = List.map .id o.messages |> List.maximum }

                    else
                        o
            in
            ( next
            , Cmd.batch
                [ if next.selected /= Nothing then
                    refetch next

                  else
                    Cmd.none
                , R.fetch model.config Nothing GotReleases
                ]
            , NoOut
            )

        Ok ( "viewer-back", _ ) ->
            -- The browser's Back closed the viewer (its history entry is
            -- spent already: nothing to go back over).
            closeViewer False model

        -- A long press on a reaction chip (or null: a press elsewhere
        -- put the list away).
        Ok ( "react-who", payload ) ->
            ( { model
                | who =
                    D.decodeValue
                        (D.nullable
                            (D.map7 Who
                                (D.field "message_id" D.int)
                                (D.field "reaction" D.string)
                                (D.field "x" D.float)
                                (D.field "right" D.float)
                                (D.field "top" D.float)
                                (D.field "bottom" D.float)
                                (D.field "vw" D.float)
                            )
                        )
                        payload
                        |> Result.withDefault Nothing
              }
            , Cmd.none
            , NoOut
            )

        -- The composer's pane, measured (`Workspace.Composer`).
        Ok ( "composer", payload ) ->
            case D.decodeValue Composer.seen payload of
                Ok seen ->
                    ( { model | seen = seen }, Cmd.none, NoOut )

                Err _ ->
                    ( model, Cmd.none, NoOut )

        Ok ( "scrolled", payload ) ->
            case D.decodeValue (D.field "at_bottom" D.bool) payload of
                Ok at ->
                    let
                        ( next, cmd ) =
                            reading (Reading.Scrolled at) model
                    in
                    ( next, cmd, NoOut )

                Err _ ->
                    ( model, Cmd.none, NoOut )

        _ ->
            ( model, Cmd.none, NoOut )


{-| A message's reactions now: in place on it. A reader at the bottom
stays there as its chips come and go; anywhere else the browser keeps
what is on screen where it is (`overflow-anchor`).
-}
reactionsLanded : W.Reactions -> Model -> ( Model, Cmd Msg, Out )
reactionsLanded r model =
    let
        set m =
            if m.id == r.messageId then
                { m | reactions = r.reactions }

            else
                m

        -- On the reader's own words, seen here: their bell's reaction
        -- note is read (the mark at the newest message, the reactions
        -- seen now).
        mine =
            model.current
                |> Maybe.map .messages
                |> Maybe.withDefault []
                |> List.any
                    (\m ->
                        m.id
                            == r.messageId
                            && (case m.author of
                                    Person p ->
                                        p.id == model.me

                                    Agent _ ->
                                        False
                               )
                    )

        ( next, read ) =
            if mine then
                reading Reading.Noted model

            else
                ( model, Cmd.none )
    in
    ( { next | current = Maybe.map (\o -> { o | messages = List.map set o.messages }) next.current } |> changed [ Since.Words r.messageId ]
    , Cmd.batch
        [ if Reading.follows model then
            workspaceScroll "bottom"

          else
            Cmd.none
        , read
        ]
    , NoOut
    )


{-| The `@` picker's people: while a tag is being typed at the end of the
words (and Escape has not put the picker away), the Workspace's people but
the reader whose names start with what follows the `@`, five at most; a
name typed in full is not offered again.
-}
mentionChoices : Model -> List W.Someone
mentionChoices model =
    if model.mentionShut then
        []

    else
        case Text.mentionQuery model.draft of
            Just query ->
                let
                    q =
                        String.toLower query
                in
                model.people
                    |> List.filter
                        (\p ->
                            p.id
                                /= model.me
                                && String.startsWith q (String.toLower p.name)
                                && q
                                /= String.toLower p.name
                        )
                    |> List.take 5

            Nothing ->
                []


{-| The `#` picker's threads: while a reference is being typed at the end
of the words (and Escape has not put the picker away), the Workspace's
threads but the open one whose titles hold what follows the `#` (any
case; a hyphen matches a space), or whose id starts with it: the open
ones first, then the archived, each newest activity first, six at most.
An id typed in full is a reference already: nothing is offered.
-}
refChoices : Model -> List Thread
refChoices model =
    if model.mentionShut then
        []

    else
        case Text.refQuery model.draft of
            Just query ->
                let
                    plain words =
                        String.toLower words |> String.replace "-" " "

                    q =
                        plain query

                    known =
                        model.threads ++ List.filter (\r -> not (List.any (\t -> t.id == r.id) model.threads)) model.refThreads

                    digits =
                        query /= "" && String.all Char.isDigit query
                in
                if digits && List.any (\t -> String.fromInt t.id == query) known then
                    []

                else
                    known
                        |> List.filter
                            (\t ->
                                Just t.id
                                    /= model.selected
                                    && (String.contains q (plain t.title) || (digits && String.startsWith query (String.fromInt t.id)))
                            )
                        |> List.sortBy
                            (\t ->
                                ( if t.archived then
                                    1

                                  else
                                    0
                                , negate t.lastMessageMs
                                )
                            )
                        |> List.take 6

            Nothing ->
                []


{-| One of the composer's picker's choices: a person (`@`) or a thread
(`#`).
-}
type Choice
    = ChoosePerson W.Someone
    | ChooseThread Thread
    | ChooseLink ( String, String, String )


pickChoices : Model -> List Choice
pickChoices model =
    case Text.pickQuery model.draft of
        Just ( '#', _ ) ->
            List.map ChooseThread (refChoices model) ++ List.map ChooseLink (linkChoices model)

        Just _ ->
            List.map ChoosePerson (mentionChoices model)

        Nothing ->
            []


choose : Choice -> Msg
choose choice =
    case choice of
        ChoosePerson p ->
            Mention p

        ChooseThread t ->
            Refer t

        ChooseLink l ->
            ReferLink l


{-| The `#` picker's docs, views and saved queries: while a reference is
being typed, those whose title or key holds what follows the `#` (any
case; a hyphen matches a space; a leading `doc:`, `view:` or `query:`
narrows to that kind), docs first, four at most.
-}
linkChoices : Model -> List ( String, String, String )
linkChoices model =
    if model.mentionShut then
        []

    else
        case Text.refQuery model.draft of
            Just query ->
                let
                    plain words =
                        String.toLower words |> String.replace "-" " "

                    ( only, rest ) =
                        case String.split ":" query of
                            [ k, r ] ->
                                if List.member k [ "doc", "view", "query" ] then
                                    ( Just k, r )

                                else
                                    ( Nothing, query )

                            _ ->
                                ( Nothing, query )

                    q =
                        plain rest
                in
                if query /= "" && String.all Char.isDigit query then
                    []

                else
                    model.refLinks
                        |> List.filter
                            (\( kind, key, named ) ->
                                (only == Nothing || only == Just kind)
                                    && (String.contains q (plain named) || String.contains q (plain key))
                            )
                        |> List.take 4

            Nothing ->
                []


fetchRefLinks : Config -> Cmd Msg
fetchRefLinks config =
    Api.get config
        (config.apiBase ++ "/doc-links")
        (D.map3 (\docs views queries -> docs ++ views ++ queries)
            (D.field "docs" (D.list (D.map2 (\k t -> ( "doc", k, t )) (D.field "slug" D.string) (D.field "title" D.string))))
            (D.oneOf [ D.field "views" (D.list (D.map2 (\k t -> ( "view", k, t )) (D.field "slug" D.string) (D.field "name" D.string))), D.succeed [] ])
            (D.oneOf [ D.field "queries" (D.list (D.map (\k -> ( "query", k, k )) (D.field "name" D.string))), D.succeed [] ])
        )
        GotRefLinks


{-| Who is typing, in words: one name, two, or several.
-}
typingWords : List String -> String
typingWords names =
    case names of
        [] ->
            ""

        [ one ] ->
            one ++ " is typing"

        [ one, two ] ->
            one ++ " and " ++ two ++ " are typing"

        _ ->
            "Several people are typing"


{-| Whether anybody sees the page now.
-}
looked : Bool -> Model -> ( Model, Cmd Msg, Out )
looked seen model =
    let
        -- Under the Search Desk the page is not looked at.
        visible =
            seen && not model.desk.on

        ( next, read ) =
            reading (Reading.Looked visible) { model | pageSeen = seen }

        ( told, docs, out ) =
            Maybe.map (Docs.looked (docsContext next)) next.docs |> docsTold next
    in
    ( told, Cmd.batch [ docs, read ], out )


docsHeard : Follow.Heard -> Model -> ( Model, Cmd Msg, Out )
docsHeard what model =
    Maybe.map (Docs.heard (docsContext model) what) model.docs |> docsTold model


docsTold : Model -> Maybe ( Docs.Model, Cmd Docs.Msg ) -> ( Model, Cmd Msg, Out )
docsTold model told =
    case told of
        Just ( docs, cmd ) ->
            ( { model | docs = Just docs }, Cmd.map DocsMsg cmd, NoOut )

        Nothing ->
            ( model, Cmd.none, NoOut )


{-| A lobby line about a thread: a status, or a message anywhere.
-}
activityLine : D.Value -> Model -> ( Model, Cmd Msg, Out )
activityLine payload model =
    case ( D.decodeValue W.activityDecoder payload, D.decodeValue W.statusEventDecoder payload ) of
        ( Ok a, Ok s ) ->
            if a.kind == "status" then
                -- The list shows what the agent is doing in each thread.
                ( setStatus s.threadId s.status model, Cmd.none, NoOut )

            else
                activity a model

        ( Ok a, Err _ ) ->
            activity a model

        _ ->
            ( model, Cmd.none, NoOut )


setStatus : Int -> Maybe W.Status -> Model -> Model
setStatus threadId status model =
    { model
        | threads =
            List.map
                (\t ->
                    if t.id == threadId then
                        { t | status = status }

                    else
                        t
                )
                model.threads
        , current =
            Maybe.map
                (\o ->
                    if o.thread.id == threadId then
                        let
                            t =
                                o.thread
                        in
                        { o | thread = { t | status = status } }

                    else
                        o
                )
                model.current
    }
        |> changed [ Since.Status threadId ]


{-| The open thread's record, as heard or as saved: newer than any read
sent before it.
-}
setRecord : Int -> Maybe W.Record -> Model -> Model
setRecord threadId record model =
    { model
        | current =
            Maybe.map
                (\o ->
                    if o.thread.id == threadId then
                        { o | record = record }

                    else
                        o
                )
                model.current
        , since = Since.heard [ Since.Recorded threadId ] model.since
    }


{-| The open thread, archived or back: its head's button follows.
-}
markArchived : Int -> Bool -> Model -> Model
markArchived threadId archived model =
    { model
        | current =
            Maybe.map
                (\o ->
                    if o.thread.id == threadId then
                        let
                            t =
                                o.thread
                        in
                        { o | thread = { t | archived = archived } }

                    else
                        o
                )
                model.current
    }
        |> (\next -> { next | since = Since.archived threadId archived next.since })


activity : W.Activity -> Model -> ( Model, Cmd Msg, Out )
activity a model =
    case a.kind of
        "archived" ->
            -- Out of the open list; where archived ones show, the list
            -- is asked again for its row and its record (said again when
            -- an archived thread's summary is rewritten).
            markArchived a.threadId True { model | threads = archivedRow a.threadId True model } |> intoArchive

        "unarchived" ->
            -- Back in the open list (asked again: it may be pages away);
            -- undimmed where archived ones show.
            { model | threads = archivedRow a.threadId False model } |> markArchived a.threadId False |> backInList

        "status" ->
            -- (The row's status: `listStatus`, before this.)
            ( model, Cmd.none, NoOut )

        "thread" ->
            ( retitle a.threadId (Maybe.withDefault "" a.title) model, Cmd.none, NoOut )

        "agents" ->
            -- Someone's agent was added, asked for, answered or removed:
            -- "My agent", when the settings are open, reads itself again.
            case model.settings of
                Just panel ->
                    let
                        ( next, cmd ) =
                            Settings.refreshAgents panel
                    in
                    ( { model | settings = Just next }, Cmd.map SettingsMsg cmd, NoOut )

                Nothing ->
                    ( model, Cmd.none, NoOut )

        kind ->
            let
                known =
                    List.any (\t -> t.id == a.threadId) model.threads

                isOpen =
                    model.selected == Just a.threadId

                counts =
                    (kind == "text" || kind == "approval") && a.authorId /= Just model.me && not isOpen

                -- In the open thread it is, unless the pane goes along.
                under =
                    isOpen && model.current /= Nothing && not (Reading.follows model) && (kind == "text" || kind == "approval") && a.authorId /= Just model.me

                -- Kept, for a list read before it and come after.
                noted =
                    case a.messageId of
                        Just id ->
                            if kind == "text" || kind == "approval" then
                                { model | since = Since.line a.threadId { id = id, unread = counts || under } model.since }

                            else
                                model

                        Nothing ->
                            model
            in
            if not known || kind == "approval" || kind == "answer" || kind == "withdrawn" then
                -- A thread the list has not got, or a card asked,
                -- answered or withdrawn (the pins move): the first page again.
                relist noted

            else if Maybe.map (\id -> Since.counted a.threadId id model.since) a.messageId == Just True then
                -- The list has it: it was read after the message was in.
                ( noted, Cmd.none, NoOut )

            else
                let
                    bumped =
                        model.threads
                            |> List.map
                                (\t ->
                                    if t.id == a.threadId then
                                        { t
                                            | unread =
                                                if counts then
                                                    t.unread + 1

                                                else
                                                    t.unread
                                            , messages =
                                                if kind == "text" then
                                                    t.messages + 1

                                                else
                                                    t.messages
                                            , participants =
                                                case ( kind, a.authorId, a.preview ) of
                                                    ( "text", Just author, Just p ) ->
                                                        if p.agent || List.any (\w -> w.id == author) t.participants then
                                                            t.participants

                                                        else
                                                            t.participants ++ [ { id = author, name = p.name } ]

                                                    _ ->
                                                        t.participants
                                            , lastMessageMs = Maybe.withDefault t.lastMessageMs a.at
                                            , lastMessageId = Maybe.withDefault t.lastMessageId a.messageId
                                            , preview =
                                                case a.preview of
                                                    Just p ->
                                                        Just p

                                                    Nothing ->
                                                        t.preview
                                        }

                                    else
                                        t
                                )
                            |> ordered
                in
                ( { noted | threads = bumped }, Cmd.none, NoOut )



-- WHAT THE THREAD SHOWS


{-| A thread's rows: a day's separator, a group of one author's messages
(each agent its own author), a quiet status line, an approval card, a
builder's handover. Answers are not rows: the card wears its stamp.
-}
type Row
    = Day String
    | Group { author : Author, mine : Bool, at : Int, messages : List Message }
    | Quiet Message
    | CardRow Message
    | ArchiveRow Message W.ArchiveCard
    | Handover Message
    | DocLine W.DocEvent
    | SearchRow SearchLines.Run


rows : Time.Zone -> Int -> String -> List Message -> List Row
rows zone now me messages =
    rowsWith zone now me messages [] []


{-| The rows, with each doc change's quiet line where it stands: after the
message it followed (`afterId`), before any message after it; a line ends
a group, as any quiet line does. An agent's searches stand the same way,
among the doc lines by their time; one that follows another search of the
same agent with nothing between is folded into its line
(`Workspace.SearchLines.join`).
-}
rowsWith : Time.Zone -> Int -> String -> List Message -> List W.DocEvent -> List SearchLines.Search -> List Row
rowsWith zone now me messages events searches =
    let
        -- A tap on an archive card is not a row either: its card says it.
        shown =
            List.filter (\m -> m.kind /= "answer" && m.archiveTap == Nothing) messages

        -- After the same message, by their time (a doc line's: its last change).
        sorted =
            List.sortBy Tuple.first
                (List.map (\e -> ( ( e.afterId, e.at, e.id ), Changed e )) events
                    ++ List.map (\s -> ( ( s.afterId, s.at, s.id ), Searched s )) searches
                )
                |> List.map Tuple.second

        ids =
            List.map .id shown

        -- Each line goes after the last shown message at or before its afterId.
        anchor line =
            let
                afterId =
                    case line of
                        Changed e ->
                            e.afterId

                        Searched s ->
                            s.afterId
            in
            ids |> List.filter (\id -> id <= afterId) |> List.maximum |> Maybe.withDefault 0

        lead =
            List.filter (\e -> anchor e == 0) sorted

        items =
            List.map Right lead
                ++ List.concatMap (\m -> Left m :: List.map Right (List.filter (\e -> anchor e == m.id) sorted)) shown

        fold item ( acc, lastDay, lastAuthor ) =
            case item of
                Left m ->
                    step zone now me m ( acc, lastDay, lastAuthor )

                Right (Changed e) ->
                    ( DocLine e :: acc, lastDay, Nothing )

                Right (Searched s) ->
                    ( case acc of
                        (SearchRow run) :: before ->
                            case SearchLines.join run s of
                                Just longer ->
                                    SearchRow longer :: before

                                Nothing ->
                                    SearchRow (SearchLines.one s) :: acc

                        _ ->
                            SearchRow (SearchLines.one s) :: acc
                    , lastDay
                    , Nothing
                    )
    in
    items
        |> List.foldl fold ( [], Nothing, Nothing )
        |> (\( acc, _, _ ) -> List.reverse acc)


type Either a b
    = Left a
    | Right b


{-| A quiet line of the flow that is no message.
-}
type Line
    = Changed W.DocEvent
    | Searched SearchLines.Search


step : Time.Zone -> Int -> String -> Message -> ( List Row, Maybe String, Maybe ( String, Int ) ) -> ( List Row, Maybe String, Maybe ( String, Int ) )
step zone now me m ( acc, lastDay, lastAuthor ) =
    let
        day =
            dayLabel zone now m.at

        withDay =
            if Just day /= lastDay then
                Day day :: acc

            else
                acc

        key =
            authorKey m.author

        sameGroup =
            Just day
                == lastDay
                && (case lastAuthor of
                        Just ( k, at ) ->
                            k == key && m.at - at < 5 * 60 * 1000

                        Nothing ->
                            False
                   )

        said =
            case ( sameGroup, withDay ) of
                ( True, (Group g) :: rest ) ->
                    ( Group { g | messages = g.messages ++ [ m ] } :: rest, Just day, Just ( key, m.at ) )

                _ ->
                    ( Group { author = m.author, mine = key == "u:" ++ me, at = m.at, messages = [ m ] } :: withDay, Just day, Just ( key, m.at ) )
    in
    case m.kind of
        "status" ->
            ( Quiet m :: withDay, Just day, Nothing )

        "approval" ->
            ( CardRow m :: withDay, Just day, Nothing )

        "handover" ->
            ( Handover m :: withDay, Just day, Nothing )

        "move" ->
            ( Quiet m :: withDay, Just day, Nothing )

        _ ->
            -- A card in a state this client does not know is its message's words.
            case
                ( m.archive
                    |> Maybe.andThen
                        (\card ->
                            if Archive.phase 0 card == Archive.Other then
                                Nothing

                            else
                                Just card
                        )
                , isAgent m.author
                )
            of
                ( Just card, True ) ->
                    -- The agent's archive card: the card alone (its words
                    -- are the card's plain copy).
                    ( ArchiveRow m card :: withDay, Just day, Nothing )

                ( Just card, False ) ->
                    -- A person's "Archive?", then the card it asked for.
                    let
                        ( withWords, _, _ ) =
                            said
                    in
                    ( ArchiveRow m card :: withWords, Just day, Nothing )

                ( Nothing, _ ) ->
                    said


authorKey : Author -> String
authorKey author =
    case author of
        Person p ->
            "u:" ++ p.id

        Agent a ->
            "agent:" ++ Maybe.withDefault "" (Maybe.map String.fromInt a.id)


isAgent : Author -> Bool
isAgent author =
    case author of
        Agent _ ->
            True

        Person _ ->
            False


{-| The chips over the composer: the newest message's quick replies when
it is the agent's and nothing came after it (nor is on its way), else the
role's shortcuts.
-}
chips : Model -> ( Bool, List Shortcut )
chips model =
    let
        newest =
            model.current
                |> Maybe.andThen (\o -> o.messages |> List.filter (\m -> m.kind /= "answer") |> List.reverse |> List.head)
    in
    case newest of
        Just m ->
            if isAgent m.author && m.replies /= [] && pendingHere model == [] then
                ( True, List.map (\r -> { label = r, action = "send" }) m.replies )

            else
                ( False, shortcutsHere model )

        Nothing ->
            ( False, shortcutsHere model )


{-| The role's chips where they make sense: "Archive?" only in an open
thread that is here (never a new one, never an archived one).
-}
shortcutsHere : Model -> List Shortcut
shortcutsHere model =
    case model.current of
        Just o ->
            if o.thread.archived then
                List.filter (\c -> c.action /= "archive") model.shortcuts

            else
                model.shortcuts

        Nothing ->
            List.filter (\c -> c.action /= "archive") model.shortcuts



-- TIME WORDS


dayLabel : Time.Zone -> Int -> Int -> String
dayLabel zone now at =
    let
        dayOf ms =
            let
                q =
                    Time.millisToPosix ms
            in
            ( Time.toYear zone q, Time.toMonth zone q, Time.toDay zone q )

        p =
            Time.millisToPosix at
    in
    if dayOf at == dayOf now then
        "Today"

    else if dayOf at == dayOf (now - 86400000) then
        "Yesterday"

    else
        weekday (Time.toWeekday zone p) ++ " " ++ String.fromInt (Time.toDay zone p) ++ " " ++ month (Time.toMonth zone p)


ago : Time.Zone -> Int -> Int -> String
ago zone now at =
    if dayLabel zone now at == "Today" then
        clock zone at

    else
        dayLabel zone now at



-- SUBSCRIPTIONS


subscriptions : Model -> Sub Msg
subscriptions model =
    Sub.batch
        [ workspaceIn Incoming
        , Time.every 30000 Tick
        , Browser.Events.onVisibilityChange Looked
        , if model.typing /= [] then
            Time.every 1000 TypingTick

          else
            Sub.none
        , if viewerShown model then
            -- The viewer's keys: Escape closes, the arrows move (and stop
            -- at the ends); the arrow that had the focus says so.
            -- On a grid under review (`Review.key`): P picks the variant,
            -- Shift and P just the page, the arrows
            -- are a text field's own while one has the focus, and Escape
            -- leaves a field, then the tray, then the viewer. And the
            -- viewer's own (`Viewer.key`): F for the image's mode, and
            -- the keys that scroll an image at its full width.
            Browser.Events.onKeyDown
                (Review.pressedDecoder
                    |> D.andThen
                        (\event ->
                            case
                                Viewer.key
                                    { reviewing = viewerCell model /= Nothing
                                    , tray = model.reviewTray
                                    , picks = viewerPick model /= Nothing
                                    , grid = viewerOnGrid model
                                    , map = model.viewerMap
                                    , look = viewerLook model
                                    }
                                    event
                            of
                                Viewer.NoKey ->
                                    D.fail "other"

                                Viewer.ScrollBy scroll ->
                                    D.succeed (ViewerScroll scroll)

                                Viewer.ToggleMode ->
                                    D.succeed (ViewerToggleMode event.id)

                                Viewer.FoldMap ->
                                    D.succeed (ViewerMap False)

                                Viewer.Shared Review.NoKey ->
                                    D.fail "other"

                                Viewer.Shared Review.CloseViewer ->
                                    D.succeed Escape

                                -- The arrow that had the focus says so.
                                Viewer.Shared (Review.Move dx dy) ->
                                    D.succeed (ViewerMove dx dy (Just event.id))

                                Viewer.Shared other ->
                                    D.succeed (ViewerKey other)
                        )
                )

          else if model.renaming /= Nothing || model.reacting /= Nothing || model.card /= Nothing then
            Browser.Events.onKeyDown
                (D.field "key" D.string
                    |> D.andThen
                        (\k ->
                            if k == "Escape" then
                                D.succeed Escape

                            else
                                D.fail "other"
                        )
                )

          else
            Sub.none
        ]



-- VIEW


view : Model -> Html Msg
view model =
    let
        -- A board, like the settings, takes the whole width: a board IS
        -- the list. A doc's editor lives in the content, beside the rail.
        editing =
            onDocs model && (model.docs |> Maybe.map Docs.boardShown) == Just True
    in
    TwoPane.view
        { side = TwoPane.RailLeft
        , width =
            if onAgent model || editing then
                TwoPane.Whole

            else
                TwoPane.WithRail
        , open = detailOpen model
        , railLabel = railLabel model
        , rail = railView model
        , contentAttrs =
            if takesImages model then
                [ classList [ ( "is-dragging", model.dragging ) ]
                , E.preventDefaultOn "dragover" (withFiles (D.succeed ( DragOver True, True )))
                , E.on "dragleave" (D.succeed (DragOver False))
                , E.preventDefaultOn "drop" (withFiles (D.map (\fs -> ( dropped fs, True )) (D.at [ "dataTransfer", "files" ] (D.list File.decoder))))
                ]

            else
                []
        , content = contentView model
        , covered = model.desk.on
        , over = [ deskView model, whoView model, cardOver model, viewerView model, saidView model.said ]
        }


{-| The Search Desk, over the page. A thread in its pane is drawn as the
thread page draws it (the same rows), to be read and not acted on.
-}
deskView : Model -> Html Msg
deskView model =
    Desk.view
        { config = model.config
        , zone = model.zone
        , now = model.now
        , people = model.people
        , threads = model.threads
        , toMsg = DeskMsg
        , thread =
            \page message ->
                let
                    quiet =
                        { model
                            | arrived = Set.empty
                            , reacting = Nothing
                            , finding = Just { thread = page.thread.id, message = message, back = "", q = "", from = Nothing, matches = Nothing, results = [], shown = Nothing, n = 0 }
                        }
                in
                rowsWith model.zone model.now model.me page.messages page.docEvents []
                    |> List.indexedMap (\i r -> ( rowKey i r, rowView quiet r ))
        , head =
            \author ->
                case author of
                    Person p ->
                        personAv Person.S18 model p

                    Agent _ ->
                        Html.span [ class "av-av is-agent is-18", A.attribute "aria-hidden" "true" ] [ Icon.icon "sparkles" Icon.S12 ]
        , authorName =
            \author ->
                case author of
                    Person p ->
                        p.name

                    Agent a ->
                        Actor.sentence (Actor.agentName model.config a)
        , backTo =
            \thread ->
                case thread of
                    Just id ->
                        pathTo model (Route.Thread id)

                    Nothing ->
                        pathTo model Route.Inbox
        }
        model.desk


{-| The card of the person pressed, else of the one under the mouse
(`Workspace.PersonCard`), as they are now.
-}
cardOver : Model -> Html Msg
cardOver model =
    let
        up =
            case model.card of
                Just pinned ->
                    Just pinned

                -- Until the people are read nobody is known to be gone.
                Nothing ->
                    if model.people == [] then
                        Nothing

                    else
                        PersonHover.shown model.hover |> Maybe.map PersonCard.hovered
    in
    case up of
        Just open_ ->
            PersonCard.view
                { pageBase = model.config.pageBase
                , zone = model.zone
                , src = (faces model { id = open_.id, name = open_.name, photo = Nothing }).src
                , here = List.filter (\p -> p.id == open_.id) model.people |> List.head
                , online = Online.is open_.id model.online
                }
                open_
                |> Html.map CardMsg

        Nothing ->
            Html.text ""


{-| Why a pin is back as it was, where the board says why a card is: a
line at the foot of the page, said aloud, until it is closed or another
pin is pressed.
-}
saidView : Maybe String -> Html Msg
saidView said =
    Html.div [ class "av-board-said av-pin-said", classList [ ( "is-loud", said /= Nothing ) ], id "av-pin-said" ]
        [ Html.p [ A.attribute "role" "status" ] [ Html.text (Maybe.withDefault "" said) ]
        , if said == Nothing then
            Html.text ""

          else
            Html.button [ A.type_ "button", class "av-board-said-close", id "av-pin-said-close", A.attribute "aria-label" "Close", E.onClick CloseSaid ]
                [ Icon.icon "x-mark" Icon.S16 ]
        ]


{-| Who reacted, after a long press on a reaction chip (a touch screen
has no hover for the chip's tip): the kind, then the names (eight, then
"+N more"), floating just over the chip (under it near the top of the
screen), inside the screen. A press anywhere else, or Escape, puts it
away (`workspace.js`); the press itself never toggled the reaction.
-}
whoView : Model -> Html Msg
whoView model =
    case model.who of
        Just w ->
            let
                found =
                    model.current
                        |> Maybe.map .messages
                        |> Maybe.withDefault []
                        |> List.filter (\m -> m.id == w.messageId)
                        |> List.concatMap .reactions
                        |> List.filter (\r -> r.reaction == w.reaction)
                        |> List.head

                label =
                    model.reactionKinds
                        |> List.filter (\k -> k.reaction == w.reaction)
                        |> List.head
                        |> Maybe.map (\k -> k.glyph ++ " " ++ k.label)
                        |> Maybe.withDefault w.reaction

                below =
                    w.top < 140
            in
            case found of
                Just r ->
                    Html.div
                        [ class "av-who"
                        , id "av-who"
                        , classList [ ( "is-below", below ) ]
                        , A.attribute "role" "status"

                        -- Lined up with the chip: its left edge on the chip's
                        -- in the screen's left half, its right edge on the
                        -- chip's in the right half; 8px inside the screen.
                        , if w.x + w.right < w.vw then
                            A.style "left" (String.fromFloat (max 8 w.x) ++ "px")

                          else
                            A.style "right" (String.fromFloat (max 8 (w.vw - w.right)) ++ "px")
                        , A.style "top"
                            (String.fromFloat
                                (if below then
                                    w.bottom

                                 else
                                    w.top
                                )
                                ++ "px"
                            )
                        ]
                        [ Html.p [ class "av-who-kind" ] [ Html.text label ]
                        , Html.ul [ class "av-who-names" ]
                            (List.map (\p -> Html.li [] [ Html.text (nameOf model p) ]) (List.take 8 r.by)
                                ++ (if List.length r.by > 8 then
                                        [ Html.li [ class "av-who-more" ] [ Html.text ("+" ++ String.fromInt (List.length r.by - 8) ++ " more") ] ]

                                    else
                                        []
                                   )
                            )
                        ]

                Nothing ->
                    Html.text ""

        Nothing ->
            Html.text ""


nameOf : Model -> W.Named -> String
nameOf model p =
    if p.id == model.me then
        "You"

    else
        nameNow model p


{-| What someone here is called now, whatever a message was read with; someone
no longer here, as they were.
-}
nameNow : Model -> { a | id : String, name : String } -> String
nameNow model p =
    List.filter (\someone -> someone.id == p.id) model.people |> List.head |> Maybe.map .name |> Maybe.withDefault p.name


{-| What the threads' rows are drawn with (`Workspace.ThreadList`).
-}
listContext : Model -> TL.Context
listContext model =
    { zone = model.zone
    , now = model.now
    , href = \id -> pathTo model (Route.Thread id)
    , selected = model.selected
    }


{-| An archived thread's record as its row shows it: the open thread's is
the page's own (as heard or saved here), any other's as the list read it.
-}
recordOf : Model -> Thread -> Maybe W.Record
recordOf model thread =
    case model.current of
        Just o ->
            if o.thread.id == thread.id && o.record /= Nothing then
                o.record

            else
                Dict.get thread.id model.records

        Nothing ->
            Dict.get thread.id model.records


{-| Team reads itself again, when it is open.
-}
refreshTeam : Model -> ( Model, Cmd Msg, Out )
refreshTeam model =
    case model.team of
        Just team ->
            let
                ( next, cmd ) =
                    Team.refresh (isOwner model) team
            in
            ( { model | team = Just next }, Cmd.map TeamMsg cmd, NoOut )

        Nothing ->
            ( model, Cmd.none, NoOut )


{-| The rail's name, for a screen reader: the section's items.
-}
railLabel : Model -> String
railLabel model =
    if onTeam model then
        "Members"

    else if onSkills model then
        "Skills"

    else if onReleases model then
        "Releases"

    else if onDocs model && (model.docs |> Maybe.map (.at >> Q.onQueries)) == Just True then
        "Queries"

    else if onDocs model then
        "Docs"

    else
        "Threads"


{-| The section's rail (`Ui.TwoPane`): its head, then its items.
-}
railView : Model -> List (Html Msg)
railView model =
    if onTeam model then
        case model.team of
            Just team ->
                Team.railView { owner = isOwner model, me = model.me, now = model.now, pageBase = model.config.pageBase, faces = faces model } team |> List.map (Html.map TeamMsg)

            Nothing ->
                []

    else if onSkills model then
        case model.skills of
            Just skills ->
                Skills.railView { now = model.now, pageBase = model.config.pageBase, marked = [] } skills |> List.map (Html.map SkillsMsg)

            Nothing ->
                []

    else if onReleases model then
        R.columnView (releasesConfig model)

    else
        case ( onDocs model, model.docs ) of
            ( True, Just d ) ->
                Docs.columnView (docsContext model) d |> List.map (Html.map DocsMsg)

            _ ->
                [ TwoPane.head
                    [ Html.div [ class "av-named" ]
                        [ TL.title { view = model.listView, open = model.listMenu /= Nothing, press = OpenListMenu, key = ListButtonKey } ]
                    , searchDoor "av-threads-search" "Search threads and messages" (pathTo model (Route.Search "in=threads"))
                    , Html.button
                        [ A.type_ "button", class "av-btn-primary av-new", id "av-new", A.attribute "aria-label" "New thread", E.onClick NewThread ]
                        [ Icon.icon "plus" Icon.S16, Html.span [ class "av-new-label" ] [ Html.text "New thread" ] ]
                    ]
                , Html.div [ class "av-inbox", id "av-inbox" ] [ inboxBody model ]
                ]
                    ++ (case model.listMenu of
                            Just _ ->
                                TL.menu { view = model.listView, pick = PickListView, close = CloseListMenu True, key = ListMenuKey }

                            Nothing ->
                                []
                       )


inboxBody : Model -> Html Msg
inboxBody model =
    case ( model.listLoad, model.threads ) of
        ( Loading, _ ) ->
            Html.div [ class "av-list-body" ] (List.repeat 4 (Html.div [ class "av-skel" ] []))

        ( _, [] ) ->
            Html.div [ class "av-empty av-list-empty" ]
                [ Html.p []
                    [ Html.text
                        (case model.listView of
                            TL.All ->
                                "No threads yet, open or archived."

                            TL.Archived ->
                                "No archived threads yet."

                            TL.Open ->
                                "No threads yet."
                        )
                    ]
                , Html.button [ A.type_ "button", class "av-start", E.onClick NewThread ]
                    [ Icon.icon "plus" Icon.S16, Html.text "New thread" ]
                ]

        _ ->
            Keyed.node "ul"
                [ class "av-list-body" ]
                (List.map (\t -> ( String.fromInt t.id, threadItem model t )) model.threads
                    ++ (case model.listMore of
                            Just _ ->
                                [ ( "more"
                                  , Html.li [ class "av-list-more" ]
                                        [ Html.button
                                            [ A.type_ "button"
                                            , class "av-older"
                                            , id "av-more-threads"
                                            , classList [ ( "is-busy", model.loadingMore ) ]
                                            , E.onClick MoreThreads
                                            ]
                                            [ Html.text "More" ]
                                        ]
                                  )
                                ]

                            Nothing ->
                                []
                       )
                )


threadItem : Model -> Thread -> Html Msg
threadItem model thread =
    if thread.archived then
        -- An archived thread's row is its record's, as a doc's row.
        Html.li []
            [ TL.recordRow (listContext model) thread (recordOf model thread)
            , Pin.toggle { place = Pin.Row, id = "av-pin-" ++ String.fromInt thread.id, name = Just thread.title, on = thread.pinned, press = TogglePin thread.id (not thread.pinned) }
            ]

    else
        openItem model thread


openItem : Model -> Thread -> Html Msg
openItem model thread =
    let
        live =
            liveStatus model thread.status
    in
    Html.li []
        [ Html.a
            [ A.href (pathTo model (Route.Thread thread.id))
            , class "av-item"
            , A.attribute "data-rail-row" ""
            , classList
                [ ( "is-active", model.selected == Just thread.id )
                , ( "is-unread", thread.unread > 0 )
                , ( "is-pinned", thread.needsYou )
                , ( "is-pin", thread.pinned )
                ]
            ]
            [ Html.span [ class "av-item-top" ]
                [ Html.span [ class "av-item-title" ] [ Html.text thread.title ]
                , Html.span [ class "av-item-time" ] [ Html.text (ago model.zone model.now thread.lastMessageMs) ]

                -- The pin's room: its toggle floats over it (beside the link,
                -- not in it), so the row never moves as it comes and goes.
                , Html.span [ class "av-pin-room", A.attribute "aria-hidden" "true" ] []
                ]
            , Html.span [ class "av-item-sub" ]
                [ if thread.needsYou then
                    Html.span [ class "av-needs" ] [ Html.text "Needs you" ]

                  else
                    Html.text ""

                -- A message of the reader's waits here, not sent: the mark
                -- and its words stand where the preview (or the agent's
                -- status) would, so the line is never squeezed.
                , if notSent model thread.id then
                    Html.span [ class "av-unsent" ] [ Html.text "Not sent" ]

                  else
                    Html.text ""
                , case ( notSentWords model thread.id, live ) of
                    ( Just words, _ ) ->
                        Html.span [ class "av-item-preview" ] [ Html.text (words |> String.lines |> List.head |> Maybe.withDefault "" |> String.left 120) ]

                    ( Nothing, Just s ) ->
                        if workState s then
                            Html.span [ class "av-item-preview" ] [ Html.text (previewWords model thread.preview) ]

                        else
                            statusLine model.config thread.agent s

                    ( Nothing, Nothing ) ->
                        Html.span [ class "av-item-preview" ] [ Html.text (previewWords model thread.preview) ]
                , case live of
                    Just s ->
                        if workState s then
                            workChip s

                        else
                            Html.text ""

                    Nothing ->
                        Html.text ""
                , facts model thread
                , Html.span [ class "av-badge", classList [ ( "is-on", thread.unread > 0 ) ] ]
                    [ Html.text
                        (if thread.unread > 9 then
                            "9+"

                         else if thread.unread > 0 then
                            String.fromInt thread.unread

                         else
                            ""
                        )
                    ]
                ]
            ]
        , Pin.toggle { place = Pin.Row, id = "av-pin-" ++ String.fromInt thread.id, name = Just thread.title, on = thread.pinned, press = TogglePin thread.id (not thread.pinned) }
        ]


{-| The way to the Search Desk from the thread list's head, set to the
threads and their messages (All is one step from there): a magnifier,
which looks like nothing to type in, with the key in its tip.
-}
searchDoor : String -> String -> String -> Html msg
searchDoor door words href =
    Html.a [ class "av-icon-btn av-search-door", id door, A.href href, A.attribute "aria-label" words, A.attribute "data-tip" (words ++ " ( / )") ]
        [ Icon.icon "magnifying-glass" Icon.S20 ]


{-| Work the agent has in hand for a thread: `building` (being done now)
or `queued` (taken on, held behind other work). A row shows it as a small
mark and one word, keeping the newest message's line; the agent's other
states take that line as ever.
-}
workState : W.Status -> Bool
workState s =
    s.state == "building" || s.state == "queued"


{-| "Working" with a pulsing dot (still under reduced motion), or
"Queued" with a pause mark; the agent's words in the tip. A narrow row
keeps the mark and drops the word.
-}
workChip : W.Status -> Html msg
workChip s =
    let
        words =
            stateWord s.state
                ++ (if s.text == "" then
                        ""

                    else
                        " · " ++ s.text
                   )
    in
    Html.span
        [ class ("av-work is-" ++ s.state)
        , A.attribute "data-tip" words
        , A.attribute "aria-label" words
        ]
        [ if s.state == "queued" then
            Icon.icon "pause-circle" Icon.S12

          else
            Html.span [ class "av-status-dot", A.attribute "aria-hidden" "true" ] []
        , Html.span [ class "av-work-word" ] [ Html.text (stateWord s.state) ]
        ]


{-| What happened in a thread, on its second line, quiet: who has
written (their discs, four at most, then "+N"; the names in the tip),
how many messages, and how many releases named it (its room kept while
there are none). Nothing wraps: a narrow list drops the discs (the CSS).
-}
facts : Model -> Thread -> Html msg
facts model thread =
    let
        shown =
            List.take 4 thread.participants

        more =
            List.length thread.participants - List.length shown

        names =
            String.join ", " (List.map .name thread.participants)

        count icon n words =
            Html.span
                [ class "av-fact"
                , classList [ ( "is-none", n == 0 ) ]
                , A.attribute "data-tip" (String.fromInt n ++ " " ++ words)
                , A.attribute "aria-label" (String.fromInt n ++ " " ++ words)
                ]
                [ Icon.icon icon Icon.S12, Html.span [ class "av-fact-n" ] [ Html.text (String.fromInt n) ] ]
    in
    Html.span [ class "av-facts" ]
        [ if shown == [] then
            Html.text ""

          else
            Html.span [ class "av-facts-people", A.attribute "role" "img", A.attribute "aria-label" names ]
                (List.map (personAv Person.S18 model) shown
                    ++ (if more > 0 then
                            [ Html.span [ class "av-facts-more", A.attribute "data-tip" names ] [ Html.text ("+" ++ String.fromInt more) ] ]

                        else
                            []
                       )
                )
        , count "chat-bubble-left-right"
            thread.messages
            (if thread.messages == 1 then
                "message"

             else
                "messages"
            )
        , count "rocket-launch"
            thread.releases
            (if thread.releases == 1 then
                "release"

             else
                "releases"
            )
        ]


{-| Whether the reader may move this thread, and where: its starter (or
any owner) between the starter's own agent and the deployer, and only
while the starter has one. `("mine", "my agent" or its name)` or
`("main", the deployer's name)`. The server decides; this only offers it.
-}
moveFor : Model -> Thread -> Maybe ( String, String )
moveFor model t =
    case t.starterAgent of
        Just starters ->
            if model.role == "owner" || t.startedBy == Just model.me then
                case t.agent of
                    Nothing ->
                        Just
                            ( "mine"
                            , if t.startedBy == Just model.me then
                                "my agent"

                              else
                                starters.name
                            )

                    Just _ ->
                        Just ( "main", model.config.deployerName )

            else
                Nothing

        Nothing ->
            Nothing


{-| A thread's owner (and its starter's agent) as the server says now:
after a move, in the open thread's head and the list.
-}
reowned : Thread -> Model -> Model
reowned thread model =
    { model
        | current =
            Maybe.map
                (\o ->
                    if o.thread.id == thread.id then
                        let
                            t =
                                o.thread
                        in
                        -- Who listens is everyone's to know; the starter's
                        -- agent is told only to a reader who may move the
                        -- thread (the move's own answer), never on the
                        -- channel: keep it unless this answer says it.
                        { o
                            | thread =
                                { t
                                    | agent = thread.agent
                                    , starterAgent =
                                        case thread.starterAgent of
                                            Just a ->
                                                Just a

                                            Nothing ->
                                                t.starterAgent
                                }
                        }

                    else
                        o
                )
                model.current
        , threads =
            List.map
                (\t ->
                    if t.id == thread.id then
                        { t | agent = thread.agent }

                    else
                        t
                )
                model.threads
    }
        |> changed [ Since.Owner thread.id ]


{-| The list's threads in the order drawn (for tests and hosts).
-}
threadsOf : Model -> List Thread
threadsOf model =
    model.threads


{-| A thread pinned or unpinned for the reader: its row, in its place
(`ordered`), and the open thread's head.
-}
setPinned : Int -> Bool -> Model -> Model
setPinned threadId on model =
    let
        set t =
            if t.id == threadId then
                { t | pinned = on }

            else
                t
    in
    { model
        | threads = model.threads |> List.map set |> ordered
        , current = Maybe.map (\o -> { o | thread = set o.thread }) model.current
    }
        |> changed [ Since.Pinned threadId ]


{-| A list line's one line of the newest message: "Agent: ..." (a builder's
own name for its words), "You: ...", or the author's first name; an image
alone is "Photo"; a card is its state.
The line is cut to fit by CSS, never wrapped.
-}
previewWords : Model -> Maybe W.Preview -> String
previewWords model preview =
    case preview of
        Nothing ->
            "Nothing yet"

        Just p ->
            let
                mine =
                    not p.agent && p.authorId == Just model.me

                who =
                    if p.agent && p.name == W.deployer.name then
                        -- the wire's deployer ("Agent"): the workspace's name for it
                        Actor.deployerLabel model.config

                    else if p.agent then
                        p.name

                    else if mine then
                        "You"

                    else
                        p.name |> String.words |> List.head |> Maybe.withDefault p.name

                words =
                    Text.oneLine p.text

                said =
                    case p.card of
                        Just "pending" ->
                            "Ship card · waiting"

                        Just "approved" ->
                            "Approved"

                        Just "declined" ->
                            "Held"

                        Just "withdrawn" ->
                            "Ship card · withdrawn"

                        _ ->
                            if words /= "" then
                                words

                            else if p.images > 1 then
                                String.fromInt p.images ++ " photos"

                            else
                                "Photo"
            in
            case p.card of
                Just _ ->
                    said

                Nothing ->
                    who ++ ": " ++ said


liveStatus : Model -> Maybe W.Status -> Maybe W.Status
liveStatus model status =
    case status of
        Just s ->
            if model.now == 0 || s.expiresAt > model.now then
                Just s

            else
                Nothing

        Nothing ->
            Nothing


{-| A status line. In a thread a builder owns (`owner`), it says which
agent set it, as messages do: the builder's name, or the workspace's name
for the deployer ("The deployer"); in the deployer's own threads it reads as it always did.
-}
statusLine : Config -> Maybe W.ThreadAgent -> W.Status -> Html msg
statusLine config owner s =
    let
        who =
            case ( s.agent, owner ) of
                ( Just a, _ ) ->
                    a.name ++ ": "

                ( Nothing, Just _ ) ->
                    Actor.deployerLabel config ++ ": "

                ( Nothing, Nothing ) ->
                    ""
    in
    Html.span [ class ("av-status is-" ++ s.state) ]
        [ Html.span [ class "av-status-dot", A.attribute "aria-hidden" "true" ] []
        , Html.span [ class "av-status-words" ]
            [ Html.text
                (who
                    ++ stateWord s.state
                    ++ (if s.text == "" then
                            ""

                        else
                            " · " ++ s.text
                       )
                )
            ]
        , Html.span [ class "av-status-dots", A.attribute "aria-hidden" "true" ] [ Html.i [] [], Html.i [] [], Html.i [] [] ]
        ]


stateWord : String -> String
stateWord state =
    case state of
        "thinking" ->
            "Thinking"

        "building" ->
            "Working"

        "queued" ->
            "Queued"

        "gate" ->
            "Gate"

        "deploying" ->
            "Deploying"

        "waiting" ->
            "Waiting"

        other ->
            other


{-| The section's content (`Ui.TwoPane`): the item picked, or what goes
there.
-}
contentView : Model -> List (Html Msg)
contentView model =
    case ( onReleases model, model.selected, model.composing ) of
        ( False, Nothing, False ) ->
            case ( ( model.settings, model.team ), ( onDocs model, model.docs ) ) of
                ( ( Just panel, _ ), _ ) ->
                    Settings.view { owner = isOwner model, slug = model.config.slug, id = model.config.workspaceId, name = model.config.workspaceName, username = model.config.reader.name, now = model.now, zone = model.zone } panel |> List.map (Html.map SettingsMsg)

                ( ( Nothing, Just team ), _ ) ->
                    Team.contentView { owner = isOwner model, me = model.me, now = model.now, pageBase = model.config.pageBase, faces = faces model } team |> List.map (Html.map TeamMsg)

                ( ( Nothing, Nothing ), ( True, Just d ) ) ->
                    -- A doc opened from the Search Desk: its strip under
                    -- the head, as a thread's is.
                    case Docs.detailView (docsContext model) d |> List.map (Html.map DocsMsg) of
                        head :: rest ->
                            head :: docFindView model :: rest

                        [] ->
                            []

                ( ( Nothing, Nothing ), _ ) ->
                    case model.skills of
                        Just skills ->
                            -- A skill opened from the Search Desk: its
                            -- strip under the head, as a doc's is.
                            case
                                Skills.contentView
                                    { now = model.now
                                    , pageBase = model.config.pageBase
                                    , marked =
                                        case model.docFinding of
                                            Just f ->
                                                if Just model.at == pickRoute f.pick then
                                                    f.words

                                                else
                                                    []

                                            Nothing ->
                                                []
                                    }
                                    skills
                                    |> List.map (Html.map SkillsMsg)
                            of
                                head :: rest ->
                                    head :: docFindView model :: rest

                                [] ->
                                    []

                        Nothing ->
                            chatEmpty

        ( True, _, _ ) ->
            R.detailView (releasesConfig model)

        _ ->
            [ headView model
            , findView model
            , logView model
            , footView model
            ]


{-| The Chat with no thread picked: what goes there, and New thread.
-}
chatEmpty : List (Html Msg)
chatEmpty =
    [ TwoPane.empty
        { id = "av-pane-empty"
        , title = "Pick a thread, or start one."
        , words = "Threads are where you talk with the agent: ask for a change, answer its questions, approve what ships."
        , action =
            Just
                (Html.button [ A.type_ "button", class "av-btn-secondary", id "av-new-empty", E.onClick NewThread ]
                    [ Icon.icon "plus" Icon.S16, Html.text "New thread" ]
                )
        }
    ]


releasesConfig : Model -> R.ViewConfig Msg
releasesConfig model =
    { page = model.releases
    , older = model.releasesOlder
    , more = model.releasesMore
    , loadingOlder = model.releasesLoadingOlder
    , failed = model.releasesFailed
    , now = model.now
    , zone = model.zone
    , threadHref = \id -> pathTo model (Route.Thread id)
    , onOlder = OlderReleases
    , onRetry = RetryReleases
    , picked = model.releasePick
    , onPick = PickRelease
    , onBack = ReleaseBack
    , href = \v -> pathTo model (Route.Release v)
    , listHref = pathTo model Route.Releases
    , deployerName = model.config.deployerName
    }


{-| Whether what is on screen takes an image: a thread, or a new one being
written, with nothing over it. A file dropped anywhere else does nothing
(`workspace.js`, "A dropped file").
-}
takesImages : Model -> Bool
takesImages model =
    not (onReleases model) && (model.selected /= Nothing || model.composing) && not (viewerShown model)


{-| Only a drag that carries files: a link, a doc's card or selected words
dragged over the page are none of its business.
-}
withFiles : D.Decoder a -> D.Decoder a
withFiles decoder =
    D.at [ "dataTransfer", "types" ] (D.oneOf [ D.list D.string, D.map (List.map Tuple.second) (D.keyValuePairs D.string) ])
        |> D.andThen
            (\types ->
                if List.member "Files" types then
                    decoder

                else
                    D.fail "no files"
            )


dropped : List File -> Msg
dropped files =
    case files of
        f :: more ->
            Picked f more

        [] ->
            DragOver False


headView : Model -> Html Msg
headView model =
    let
        thread =
            Maybe.map .thread model.current

        status =
            thread |> Maybe.andThen (\t -> liveStatus model t.status)
    in
    Html.header [ class "av-head" ]
        [ Html.button [ A.type_ "button", class "av-icon-btn av-back", id "av-back", A.attribute "aria-label" "Threads", E.onClick Back ]
            [ Icon.icon "chevron-left" Icon.S20 ]
        , Html.div [ class "av-head-main" ]
            [ case model.renaming of
                Just text ->
                    Html.form [ class "av-rename", E.onSubmit SaveRename ]
                        [ Field.view
                            { id = "av-rename"
                            , kind = Field.Name
                            , named = Field.Aria "Thread name"
                            , look = "av-rename-input"
                            , value = text
                            , onInput = RenameChanged
                            , attrs = [ A.maxlength 80, E.onBlur SaveRename, A.attribute "enterkeyhint" "done" ]
                            }
                        ]

                Nothing ->
                    -- The title, and a pencil beside it that keeps its
                    -- room (only in a thread): both open the name for
                    -- editing (Enter or leaving the box saves, Escape
                    -- cancels).
                    Html.div [ class "av-head-name" ]
                        [ Html.button
                            [ A.type_ "button", class "av-head-title", id "av-title", E.onClick StartRename, A.attribute "data-tip" "Rename" ]
                            [ Html.text
                                (Maybe.map .title thread
                                    |> Maybe.withDefault
                                        (if model.composing then
                                            "New thread"

                                         else
                                            ""
                                        )
                                )
                            ]
                        , if thread == Nothing then
                            Html.text ""

                          else
                            Html.button [ A.type_ "button", class "av-head-edit", id "av-rename-open", A.attribute "data-tip" "Rename", A.attribute "aria-label" "Rename", E.onClick StartRename ]
                                [ Icon.icon "pencil" Icon.S16 ]
                        ]
            , -- One line under the title, always there: the agent's status
              -- while it works, else when the thread last spoke. The title
              -- never moves as the status comes and goes. A thread a
              -- builder owns (someone's own agent) leads the line with who
              -- is listening, cut before it could push anything.
              let
                active =
                    case thread of
                        Just t ->
                            if t.lastMessageMs > 0 && model.now > 0 then
                                "Active "
                                    ++ (case ago model.zone model.now t.lastMessageMs of
                                            "Yesterday" ->
                                                "yesterday"

                                            when ->
                                                when
                                       )

                            else
                                ""

                        Nothing ->
                            ""

                -- An archived thread says so, where its last activity would be.
                archivedLine =
                    case ( thread, model.current |> Maybe.andThen .record ) of
                        ( Just t, Just record ) ->
                            case ( t.archived, record.archivedMs ) of
                                ( True, Just at ) ->
                                    Just
                                        ("Archived "
                                            ++ archivedDay model at
                                            ++ (record.archivedBy |> Maybe.map (\who -> " · " ++ who.name) |> Maybe.withDefault "")
                                        )

                                _ ->
                                    Nothing

                        _ ->
                            Nothing

                rest =
                    case status of
                        Just s ->
                            statusLine model.config listener s

                        Nothing ->
                            Html.span [ class "av-head-quiet", id "av-head-quiet" ] [ Html.text (Maybe.withDefault active archivedLine) ]

                listener =
                    thread |> Maybe.andThen .agent

                move =
                    thread |> Maybe.andThen (moveFor model)

                -- Who listens: a builder (online or not), or, where the
                -- reader may move the thread to its starter's agent, the
                -- main agent. A deployer's thread nobody can move draws the
                -- line as it always did.
                listening =
                    case ( listener, move ) of
                        ( Just a, _ ) ->
                            Just
                                ("Listening: "
                                    ++ a.name
                                    ++ (if a.online then
                                            " · online"

                                        else
                                            " · offline"
                                       )
                                )

                        ( Nothing, Just _ ) ->
                            Just ("Listening: " ++ model.config.deployerName)

                        ( Nothing, Nothing ) ->
                            Nothing

                moveButton =
                    case move of
                        Just ( to, name ) ->
                            [ Html.button
                                [ A.type_ "button"
                                , class "av-head-move"
                                , id "av-move"
                                , A.attribute "data-tip" ("Move to " ++ name)
                                , A.attribute "aria-label" ("Move this thread to " ++ name)
                                , A.disabled model.moving
                                , E.onClick (Move to)
                                ]
                                [ Icon.icon "arrows-right-left" Icon.S16 ]
                            ]

                        Nothing ->
                            []
              in
              Html.div
                [ class "av-head-status"
                , classList [ ( "is-on", status /= Nothing ), ( "has-agent", listening /= Nothing ) ]
                ]
                ((case listening of
                    Just words ->
                        Html.span [ class "av-head-agent", id "av-head-agent", A.attribute "data-tip" words ]
                            [ Html.text words ]
                            :: (if status == Nothing && active == "" then
                                    [ rest ]

                                else
                                    [ Html.span [ class "av-head-sep", A.attribute "aria-hidden" "true" ] [ Html.text "·" ], rest ]
                               )

                    Nothing ->
                        [ rest ]
                 )
                    ++ moveButton
                )
            ]
        , case thread of
            Just t ->
                Pin.toggle { place = Pin.Head, id = "av-head-pin", name = Nothing, on = t.pinned, press = TogglePin t.id (not t.pinned) }

            Nothing ->
                Html.span [ class "av-icon-btn is-blank" ] []
        , case thread of
            Just t ->
                if t.archived then
                    -- Where Archive sits: the same people may (the maker, an owner).
                    Html.button [ A.type_ "button", class "av-icon-btn av-archive", id "av-unarchive", A.attribute "data-tip" "Unarchive", A.attribute "aria-label" "Unarchive", E.onClick Unarchive ]
                        [ Icon.icon "arrow-uturn-left" Icon.S20 ]

                else
                    Html.button [ A.type_ "button", class "av-icon-btn av-archive", id "av-archive", A.attribute "data-tip" "Archive", A.attribute "aria-label" "Archive", E.onClick Archive ]
                        [ Icon.icon "archive-box" Icon.S20 ]

            Nothing ->
                Html.span [ class "av-icon-btn is-blank" ] []
        ]


{-| A thread opened from the Search Desk starts as this: the message to
find, and the thread's matches once the server says them.
-}
findIn : Int -> Maybe Int -> Model -> ( Model, Cmd Msg )
findIn thread message model =
    let
        desk =
            model.desk

        read =
            desk.answer |> Maybe.map (.answer >> .read)

        -- The Desk's search while it is up; from a strip (the next result,
        -- with the Desk long gone or never opened in this visit), the
        -- strip's own.
        search =
            case ( desk.on, model.finding, model.docFinding ) of
                ( False, Just f, _ ) ->
                    { back = f.back, q = f.q, from = f.from, results = f.results }

                ( False, Nothing, Just f ) ->
                    { back = f.back, q = f.q, from = (Address.fromQuery f.back).from, results = f.results }

                _ ->
                    { back = Address.toQuery desk.address
                    , q = read |> Maybe.map .q |> Maybe.withDefault desk.address.q
                    , from = read |> Maybe.andThen .from |> Maybe.map .written
                    , results = desk.answer |> Maybe.map (.answer >> .hits >> SApi.rows) |> Maybe.withDefault []
                    }

        held =
            desk.matches
                |> Maybe.andThen
                    (\m ->
                        if desk.on && m.thread == thread then
                            Just m.matches

                        else
                            Nothing
                    )
    in
    ( { model
        | finding =
            Just
                { thread = thread
                , message = message
                , back = backAt (Address.Thread thread) message search.back
                , q = search.q
                , from = search.from
                , matches = held
                , results = search.results
                , shown = Nothing
                , n = 0
                }
      }
    , if held == Nothing then
        SApi.matches model.config thread { q = search.q, from = search.from, prefix = Maybe.map (.answer >> .matched) desk.answer /= Just "near" } (GotFindMatches thread)

      else
        Cmd.none
    )


{-| A search's address with another result picked in it.
-}
backAt : Address.Pick -> Maybe Int -> String -> String
backAt pick message back =
    let
        address =
            Address.fromQuery back
    in
    Address.toQuery { address | pick = Just pick, message = message, reading = False }


{-| Two strips' searches are one search, whichever result and message
each is at.
-}
sameSearch : String -> String -> Bool
sameSearch a b =
    let
        search back =
            let
                address =
                    Address.fromQuery back
            in
            Address.toQuery { address | pick = Nothing, message = Nothing, reading = False }
    in
    search a == search b


{-| A thread's or a doc's address with the search its strip is of, so a
reload keeps the strip (`Route.found`).
-}
foundPath : Model -> Route.Route -> String
foundPath model route =
    Route.withFound
        (case ( route, model.finding, model.docFinding ) of
            ( Route.Thread _, Just f, _ ) ->
                f.back

            ( Route.Docs _, _, Just f ) ->
                f.back

            ( Route.Skill _, _, Just f ) ->
                f.back

            _ ->
                ""
        )
        (pathTo model route)


{-| The address carries the search a thread or a doc was opened from
(`?found=`): its strip is shown. One this page already holds (it wrote
the address itself) is left as it is; else (a reload, a link, Back) it
is read again: the thread's matches, and the search's results for
"Result i of n" and the next one.
-}
strip : Maybe String -> Model -> ( Model, Cmd Msg )
strip carried model =
    case ( carried, model.at ) of
        ( Just back, Route.Thread id ) ->
            if Maybe.map .thread model.finding == Just id then
                ( model, Cmd.none )

            else
                let
                    address =
                        Address.fromQuery back

                    ( sought_, seekCmd ) =
                        seek
                            { model
                                | finding =
                                    Just
                                        { thread = id
                                        , message = address.message
                                        , back = back
                                        , q = address.q
                                        , from = address.from
                                        , matches = Nothing
                                        , results = []
                                        , shown = Nothing
                                        , n = 0
                                        }
                            }
                in
                ( sought_
                , Cmd.batch
                    [ seekCmd
                    , SApi.matches model.config id { q = address.q, from = address.from, prefix = not address.exact } (GotFindMatches id)
                    , SApi.search model.config address (GotFindResults back)
                    ]
                )

        ( Just back, Route.Docs (Route.DocPage slug) ) ->
            stripOf (Address.Doc slug) back model

        ( Just back, Route.Skill name ) ->
            stripOf (Address.Skill name) back model

        _ ->
            ( model, Cmd.none )


{-| A doc's or a skill's strip, read from the address.
-}
stripOf : Address.Pick -> String -> Model -> ( Model, Cmd Msg )
stripOf pick back model =
    if Maybe.map .pick model.docFinding == Just pick then
        ( model, Cmd.none )

    else
        let
            address =
                Address.fromQuery back

            words =
                SApi.plainWords address.q

            desk =
                model.desk

            n =
                desk.finds + 1
        in
        ( { model | docFinding = Just { pick = pick, back = back, q = address.q, words = words, results = [], n = n }, desk = { desk | finds = n } }
        , Cmd.batch
            [ workspaceFind { root = pickRoot pick, words = words, message = Nothing, n = n, row = Nothing }
            , SApi.search model.config address (GotFindResults back)
            ]
        )


{-| The page a doc or a skill found is read on, and what is marked and
scrolls there (`DocsPane.docView`, `Skills.skillView`).
-}
pickRoute : Address.Pick -> Maybe Route.Route
pickRoute pick =
    case pick of
        Address.Doc slug ->
            Just (Route.Docs (Route.DocPage slug))

        Address.Skill name ->
            Just (Route.Skill name)

        Address.Thread _ ->
            Nothing


pickRoot : Address.Pick -> String
pickRoot pick =
    case pick of
        Address.Skill _ ->
            "av-skill-page"

        _ ->
            docRoot


{-| The Desk's result after this one, if any.
-}
nextResult : Address.Pick -> List Select.Row -> Maybe Select.Row
nextResult pick results =
    let
        after left =
            case left of
                row :: rest ->
                    if row.pick == pick then
                        List.head rest

                    else
                        after rest

                [] ->
                    Nothing
    in
    after results


{-| Where a doc is read (`DocsPane.docView`): what is marked, and what
scrolls.
-}
docRoot : String
docRoot =
    "av-doc-page"


{-| A doc or a skill opened from the Search Desk: its words marked where it is
read, the first of them brought into view, and the strip above it. The
search and its results are the Desk's, or (from "next result") those of
the strip the reader came from.
-}
findDoc : Address.Pick -> List String -> Model -> ( Model, Cmd Msg )
findDoc pick words model =
    let
        desk =
            model.desk

        n =
            desk.finds + 1

        from =
            case ( model.docFinding, model.finding ) of
                ( Just f, _ ) ->
                    { back = f.back, q = f.q, results = f.results }

                ( Nothing, Just f ) ->
                    { back = f.back, q = f.q, results = f.results }

                ( Nothing, Nothing ) ->
                    { back = "", q = "", results = [] }

        search =
            if model.desk.on then
                { back = Address.toQuery desk.address
                , q = desk.answer |> Maybe.map (.answer >> .read >> .q) |> Maybe.withDefault desk.address.q
                , results = desk.answer |> Maybe.map (.answer >> .hits >> SApi.rows) |> Maybe.withDefault []
                }

            else
                from
    in
    ( { model
        | docFinding = Just { pick = pick, back = backAt pick Nothing search.back, q = search.q, words = words, results = search.results, n = n }
        , desk = { desk | finds = n }
      }
    , workspaceFind { root = pickRoot pick, words = words, message = Nothing, n = n, row = Nothing }
    )


{-| The strip over a doc opened from the Search Desk: back to the
search, the words, and the next result.
-}
docFindView : Model -> Html Msg
docFindView model =
    case model.docFinding of
        Just f ->
            if Just model.at /= pickRoute f.pick || (model.skills |> Maybe.map Skills.missing |> Maybe.withDefault False) then
                -- Not the page it is of; or a skill that is not there
                -- (a sync removed it): nothing was found in nothing.
                Html.text ""

            else
                let
                    result =
                        f.results
                            |> List.indexedMap Tuple.pair
                            |> List.filter (\( _, r ) -> r.pick == f.pick)
                            |> List.head
                            |> Maybe.map (\( i, _ ) -> ( i + 1, List.length f.results ))
                in
                Html.div
                    [ class "av-find is-doc"
                    , id "av-find"
                    , A.attribute "role" "search"
                    , A.attribute "aria-label"
                        (case f.pick of
                            Address.Skill _ ->
                                "The search this skill was opened from"

                            _ ->
                                "The search this doc was opened from"
                        )
                    ]
                    [ Html.div [ class "av-find-in" ]
                        [ Html.a [ class "av-find-link", id "av-find-back", A.href (pathTo model (Route.Search f.back)) ]
                            [ Icon.icon "chevron-left" Icon.S12, Html.text "Search" ]
                        , Html.span [ class "av-find-q" ] [ Icon.icon "magnifying-glass" Icon.S12, Html.span [ class "av-find-words" ] [ Html.text f.q ] ]
                        , Html.span [ class "av-find-grow" ] []
                        , case result of
                            Just ( i, n ) ->
                                Html.span [ class "av-find-result" ]
                                    [ Html.span [ class "av-find-quiet" ] [ Html.text ("Result " ++ String.fromInt i ++ " of " ++ String.fromInt n) ]
                                    , if nextResult f.pick f.results == Nothing then
                                        Html.text ""

                                      else
                                        Html.button [ A.type_ "button", class "av-find-link", id "av-find-result", E.onClick FindNext ]
                                            [ Html.text "next result", Html.kbd [ class "av-desk-kbd" ] [ Html.text "J" ] ]
                                    ]

                            Nothing ->
                                Html.text ""
                        , Html.button [ A.type_ "button", class "av-find-x", id "av-find-close", A.attribute "aria-label" "Close the search strip", E.onClick FindClose ]
                            [ Icon.icon "x-mark" Icon.S16 ]
                        ]
                    ]

        Nothing ->
            Html.text ""


{-| The strip under a thread's head while it was opened from the Search
Desk: back to the search, the words, where this message is among the
thread's matches (with the one before and the one after), and the next
result.
-}
findView : Model -> Html Msg
findView model =
    case model.finding of
        Just f ->
            if Just f.thread /= model.selected then
                Html.text ""

            else
                let
                    place =
                        f.matches |> Maybe.andThen (\m -> Select.place m.ids f.message |> Maybe.map (Tuple.pair m))

                    result =
                        f.results
                            |> List.indexedMap Tuple.pair
                            |> List.filter (\( _, r ) -> r.pick == Address.Thread f.thread)
                            |> List.head
                            |> Maybe.map (\( i, _ ) -> ( i + 1, List.length f.results ))

                    stepper by label icon =
                        Html.button
                            [ A.type_ "button"
                            , class "av-find-step"
                            , id
                                (if by < 0 then
                                    "av-find-prev"

                                 else
                                    "av-find-next"
                                )
                            , A.attribute "aria-label" label
                            , E.onClick (FindStep by)
                            ]
                            [ Icon.icon icon Icon.S16 ]
                in
                Html.div [ class "av-find", id "av-find", A.attribute "role" "search", A.attribute "aria-label" "The search this thread was opened from" ]
                    [ Html.div [ class "av-find-in" ]
                        [ Html.a [ class "av-find-link", id "av-find-back", A.href (pathTo model (Route.Search f.back)) ]
                            [ Icon.icon "chevron-left" Icon.S12, Html.text "Search" ]
                        , Html.span [ class "av-find-q" ] [ Icon.icon "magnifying-glass" Icon.S12, Html.span [ class "av-find-words" ] [ Html.text f.q ] ]
                        , case place of
                            Just ( _, ( i, n ) ) ->
                                Html.span [ class "av-find-place", id "av-find-place" ]
                                    [ Html.span [ class "av-find-n" ] [ Html.text (String.fromInt i ++ " of " ++ String.fromInt n) ]
                                    , Html.span [ class "av-find-quiet" ] [ Html.text " in this thread" ]
                                    ]

                            Nothing ->
                                Html.text ""
                        , if place == Nothing then
                            Html.text ""

                          else
                            Html.span [ class "av-find-steps" ]
                                [ stepper -1 "The match before" "chevron-up"
                                , stepper 1 "The match after" "chevron-down"
                                ]
                        , Html.span [ class "av-find-grow" ] []
                        , case ( result, nextResult (Address.Thread f.thread) f.results ) of
                            ( Just ( i, n ), next ) ->
                                Html.span [ class "av-find-result" ]
                                    [ Html.span [ class "av-find-quiet" ] [ Html.text ("Result " ++ String.fromInt i ++ " of " ++ String.fromInt n) ]
                                    , if next == Nothing then
                                        Html.text ""

                                      else
                                        Html.button [ A.type_ "button", class "av-find-link", id "av-find-result", E.onClick FindNext ]
                                            [ Html.text "next result", Html.kbd [ class "av-desk-kbd" ] [ Html.text "J" ] ]
                                    ]

                            _ ->
                                Html.text ""
                        , Html.button [ A.type_ "button", class "av-find-x", id "av-find-close", A.attribute "aria-label" "Close the search strip", E.onClick FindClose ]
                            [ Icon.icon "x-mark" Icon.S16 ]
                        ]
                    ]

        Nothing ->
            Html.text ""


logView : Model -> Html Msg
logView model =
    let
        messages =
            Maybe.map .messages model.current |> Maybe.withDefault []

        more =
            Maybe.map .more model.current |> Maybe.withDefault False

        threadRows =
            rowsWith model.zone
                model.now
                model.me
                messages
                (Maybe.map .docEvents model.current |> Maybe.withDefault [])
                (Maybe.map .searches model.current |> Maybe.withDefault [])
    in
    Html.div [ class "av-log", id "av-log", A.attribute "role" "log", A.attribute "aria-live" "polite" ]
        [ recordHead model
        , if more then
            Html.button [ A.type_ "button", class "av-older", E.onClick LoadOlder ] [ Html.text "Earlier" ]

          else
            Html.text ""
        , case ( model.threadLoad, threadRows, pendingHere model ) of
            ( Loading, _, _ ) ->
                Html.div [ class "av-log-loading" ] [ Html.div [ class "av-skel" ] [], Html.div [ class "av-skel is-short" ] [] ]

            ( _, [], [] ) ->
                Html.p [ class "av-empty av-log-empty" ]
                    [ Html.text
                        (if model.composing then
                            "Say what you need. The first line names it."

                         else
                            "Nothing here yet."
                        )
                    ]

            _ ->
                Keyed.node "div"
                    [ class "av-rows" ]
                    (List.indexedMap (\i r -> ( rowKey i r, rowView model r )) threadRows
                        ++ List.map (\p -> ( "p-" ++ p.ref, pendingView model p )) (pendingHere model)
                    )
        ]


rowKey : Int -> Row -> String
rowKey i row =
    case row of
        Day d ->
            "d-" ++ d

        Group g ->
            "g-" ++ (List.head g.messages |> Maybe.map (.id >> String.fromInt) |> Maybe.withDefault (String.fromInt i))

        Quiet m ->
            "q-" ++ String.fromInt m.id

        CardRow m ->
            "c-" ++ String.fromInt m.id

        ArchiveRow m _ ->
            "a-" ++ String.fromInt m.id

        Handover m ->
            "h-" ++ String.fromInt m.id

        DocLine e ->
            "e-" ++ String.fromInt e.id

        SearchRow run ->
            "s-" ++ String.fromInt run.first.id


{-| The message a search found, which the thread was opened at (or the
Search Desk's pane shows): ringed, whatever it is drawn as (a bubble, a
card, a handover, a quiet line).
-}
isFound : Model -> Message -> Bool
isFound model m =
    (model.finding |> Maybe.andThen .message) == Just m.id


{-| A card drawn by another module (the archive card), ringed when it is
the message found.
-}
foundWrap : Bool -> Html msg -> Html msg
foundWrap found card =
    if found then
        Html.div [ class "av-found-wrap" ] [ card ]

    else
        card


{-| Every message row says which message it is (`data-msg-id`), so a
link to one message can find its row.
-}
msgId : Message -> Html.Attribute msg
msgId m =
    A.attribute "data-msg-id" (String.fromInt m.id)


{-| The reader as the archive card asks: who may archive the open thread
(its maker and every owner), who may keep it open.
-}
archiveReader : Model -> Archive.Reader
archiveReader model =
    { me = model.me, role = model.role, startedBy = model.current |> Maybe.andThen (.thread >> .startedBy) }


{-| An archived thread's head, over its messages: the record, as a doc's.
-}
recordHead : Model -> Html Msg
recordHead model =
    case model.current of
        Just o ->
            case ( o.thread.archived, o.record ) of
                ( True, Just record ) ->
                    Archive.headView
                        { reader = archiveReader model
                        , title = o.thread.title
                        , day = archivedDay model
                        , releasePath = \version -> pathTo model (Route.Release version)
                        , draft = model.recordEdit
                        , edit = RecordEdit
                        , cancel = RecordEditCancel
                        , summary = RecordSummary
                        , questions = RecordQuestions
                        , save = RecordSave
                        }
                        record

                _ ->
                    Html.text ""

        Nothing ->
            Html.text ""


{-| When a thread was archived, in a sentence: "today", "yesterday", "Mon 3 Dec".
-}
archivedDay : Model -> Int -> String
archivedDay model at =
    if model.now <= 0 then
        ""

    else
        case dayLabel model.zone model.now at of
            "Today" ->
                "today"

            "Yesterday" ->
                "yesterday"

            day ->
                day


rowView : Model -> Row -> Html Msg
rowView model row =
    case row of
        Day label ->
            Html.div [ class "av-day" ] [ Html.span [] [ Html.text label ] ]

        Quiet m ->
            Html.p [ class "av-quiet", msgId m, classList [ ( "is-new", Set.member m.id model.arrived ), ( "is-found", isFound model m ) ] ] (Text.view m.body)

        CardRow m ->
            cardView model m

        ArchiveRow m card ->
            foundWrap (isFound model m) <|
                Archive.cardView
                    { reader = archiveReader model
                    , now = model.now
                    , clock = clock model.zone
                    , at = m.at
                    , messageId = m.id
                    , isNew = Set.member m.id model.arrived
                    , busy = model.answering /= Nothing
                    , agent =
                        case model.current |> Maybe.andThen (.thread >> .agent) of
                            Just a ->
                                a.name

                            Nothing ->
                                Actor.deployerLabel model.config
                    , releasePath = \version -> pathTo model (Route.Release version)
                    , tap = ArchiveTap m.id card
                    }
                    card

        Handover m ->
            handoverView model m

        DocLine e ->
            docLineView model e

        SearchRow run ->
            searchLineView model run

        Group g ->
            Html.div
                [ class "av-group"
                , classList [ ( "is-mine", g.mine ), ( "is-agent", isAgent g.author ), ( "has-chart", List.any hasChart g.messages ) ]
                ]
                [ Html.div [ class "av-group-head" ]
                    (if g.mine then
                        [ Html.span [ class "av-time" ] [ Html.text (clock model.zone g.at) ] ]

                     else
                        (case g.author of
                            -- The AGENT chip comes from the author's
                            -- kind alone; a person's name always wears
                            -- the role they wrote in, so nobody passes
                            -- for an owner or the agent by name. A
                            -- builder's name (someone's own agent) goes
                            -- before its chip; the deployer's is the
                            -- workspace's name for it (Aveline:
                            -- every agent is named, decision 12).
                            Agent a ->
                                [ Html.span [ class "av-av is-agent", A.attribute "aria-hidden" "true" ] [ Icon.icon "sparkles" Icon.S16 ]
                                , Html.span [ class "av-name av-agent-name" ]
                                    [ Html.text
                                        (case a.id of
                                            Just _ ->
                                                a.name

                                            Nothing ->
                                                Actor.deployerLabel model.config
                                        )
                                    ]
                                , Actor.chip Actor.Agent
                                ]

                            Person p ->
                                [ personButton model (List.head g.messages |> Maybe.map .id |> Maybe.withDefault 0) { id = p.id, name = p.name }
                                , roleChip p.role
                                ]
                        )
                            ++ [ Html.span [ class "av-time" ] [ Html.text (clock model.zone g.at) ] ]
                    )
                , Html.div [ class "av-group-body" ]
                    (List.map (messageView model) g.messages)
                ]


{-| Who wrote a group, at its head: their picture and name, which open their
card.
-}
personButton : Model -> Int -> W.Named -> Html Msg
personButton model messageId person =
    let
        from =
            PersonCard.fromId messageId
    in
    PersonCard.buttonView
        { open = Maybe.andThen .from model.card == Just from
        , from = from
        , person = faces model { id = person.id, name = person.name, photo = Nothing }
        }
        |> Html.map CardMsg


{-| A person as they are shown everywhere (`Ui.Person`): someone no longer
here by their initial.
-}
personAv : Person.Size -> Model -> { a | id : String, name : String } -> Html msg
personAv size model p =
    Person.view size (faces model { id = p.id, name = p.name, photo = Nothing })


{-| A person's role as they wrote: OWNER or MEMBER (nothing for no role).
-}
roleChip : Maybe String -> Html msg
roleChip role =
    case role of
        Just "owner" ->
            Html.span [ class "av-role is-owner" ] [ Html.text "OWNER" ]

        Just "member" ->
            Html.span [ class "av-role" ] [ Html.text "MEMBER" ]

        _ ->
            Html.text ""


{-| A message: its bubble (an aside quietly marked as one, its tags as
chips; its reactions under its words) and, beside it, the control that
opens the reactions (shown on hover with a mouse, always there but quiet
on a touch screen; its room is kept either way, so nothing moves).
-}
messageView : Model -> Message -> Html Msg
messageView model m =
    Html.div [ class "av-msg-row", msgId m, classList [ ( "is-picked", model.reacting == Just m.id ), ( "has-chart", hasChart m ) ] ]
        [ Html.div
            [ class "av-msg"
            , classList
                [ ( "is-new", Set.member m.id model.arrived )
                , ( "is-aside", m.aside )
                , ( "has-form", m.form /= Nothing )
                , ( "has-chart", hasChart m )
                , ( "is-found", isFound model m )
                ]
            , id ("av-m-" ++ String.fromInt m.id)
            ]
            ((if m.aside then
                [ Html.p [ class "av-aside" ] [ Html.text "Aside · not sent to the agent" ] ]

              else
                []
             )
                ++ (case m.form of
                        Just f ->
                            [ Form.view
                                { toMsg = FormMsg m.threadId f.id
                                , answeredLine =
                                    "Answered"
                                        ++ (f.answeredBy |> Maybe.map (\n -> " by " ++ n) |> Maybe.withDefault "")
                                        ++ (f.answeredAt |> Maybe.map (\at -> " · " ++ clock model.zone at) |> Maybe.withDefault "")

                                -- Only a signed-in person answers a form.
                                , answeredMark =
                                    if f.answeredBy /= Nothing then
                                        Actor.chip Actor.Person

                                    else
                                        Html.text ""
                                }
                                f
                                (Dict.get f.id model.formDrafts |> Maybe.withDefault Form.empty)

                            -- Found by a search: what it asked, in full.
                            , if isFound model m then
                                Form.asked f

                              else
                                Html.text ""
                            ]

                        Nothing ->
                            if m.answersTo /= Nothing then
                                [ Html.p [ class "av-text av-form-answer-note" ] [ Html.text "Answered the questions above." ] ]

                            else if m.review /= Nothing then
                                reviewView model m

                            else if String.isEmpty m.body then
                                []

                            else
                                bodyView model m
                   )
                ++ (case m.grid of
                        Just g ->
                            gridView model m.id g m.images ++ reviewLine model m.id g

                        Nothing ->
                            imagesView 240 m.images
                   )
                ++ reactionsView model m
            )
        , reactButton model m
        ]


{-| The keys of the drafts to ask this browser for: each open form in
`messages` that has no draft here yet, and each grid with no review
being written here, under the reader's account
(`model.me`, which must be the account as the thread's page says it).
-}
draftKeys : Model -> List Message -> List String
draftKeys model messages =
    if model.me == "" then
        []

    else
        List.filterMap
            (\m ->
                case ( m.form, m.grid ) of
                    ( Just f, _ ) ->
                        if f.state == "open" && not (Dict.member f.id model.formDrafts) then
                            Just (Form.stashKey model.me f.id)

                        else
                            Nothing

                    ( Nothing, Just _ ) ->
                        if Dict.member m.id model.reviewDrafts then
                            Nothing

                        else
                            Just (Review.stashKey model.me m.id)

                    ( Nothing, Nothing ) ->
                        Nothing
            )
            messages


{-| A form's message: a pick, a word, a step (focus follows to the new
question), a key, or Send. The draft is kept in this browser as it
changes, so a reload or leaving the thread loses nothing.
-}
formMsg : Int -> Int -> Form.Msg -> Model -> ( Model, Cmd Msg, Out )
formMsg threadId formId fmsg model =
    let
        found =
            model.current
                |> Maybe.map .messages
                |> Maybe.withDefault []
                |> List.filterMap .form
                |> List.filter (\f -> f.id == formId)
                |> List.head

        draft =
            Dict.get formId model.formDrafts |> Maybe.withDefault Form.empty
    in
    case found of
        Nothing ->
            ( model, Cmd.none, NoOut )

        Just form ->
            let
                count =
                    List.length form.questions

                single =
                    count == 1

                -- A key, as the step it stands for.
                resolved =
                    case fmsg of
                        Form.Key key ->
                            case ( key, String.toInt key ) of
                                ( _, Just d ) ->
                                    case List.drop draft.step form.questions |> List.head |> Maybe.andThen (\q -> List.drop (d - 1) q.options |> List.head) of
                                        Just o ->
                                            Just (Form.Choose draft.step o.label)

                                        Nothing ->
                                            Nothing

                                ( "Enter", _ ) ->
                                    if single || draft.step >= count then
                                        Just Form.Send

                                    else
                                        Just (Form.Step (draft.step + 1))

                                ( "ArrowRight", _ ) ->
                                    Just (Form.Step (draft.step + 1))

                                ( "ArrowLeft", _ ) ->
                                    Just (Form.Step (draft.step - 1))

                                _ ->
                                    Nothing

                        other ->
                            Just other
            in
            case resolved of
                Nothing ->
                    ( model, Cmd.none, NoOut )

                Just Form.Send ->
                    ( { model | formDrafts = Dict.insert formId { draft | sending = True, error = Nothing } model.formDrafts }
                    , Api.post model.config
                        (model.config.apiBase ++ "/threads/" ++ String.fromInt threadId ++ "/forms/" ++ String.fromInt formId ++ "/answer")
                        (Enc.object [ ( "answers", Form.encodeAnswers form draft ) ])
                        (D.field "message" W.messageDecoder)
                        (FormSent formId)
                    , NoOut
                    )

                Just m ->
                    let
                        next =
                            Form.update form m draft

                        stepped =
                            next.step /= draft.step
                    in
                    ( { model | formDrafts = Dict.insert formId next model.formDrafts }
                    , Cmd.batch
                        [ workspaceStash { key = Form.stashKey model.me formId, value = Form.encodeDraft next }
                        , if stepped then
                            workspaceFocus ("av-form-" ++ String.fromInt formId ++ "-q-" ++ String.fromInt next.step)

                          else
                            Cmd.none
                        ]
                    , NoOut
                    )


{-| A message's words: text with its tags and references as chips, and up
to `Workspace.Rules.max_charts/0` (3) `chart` blocks drawn in place, each
in a box of fixed height kept before its rows arrive (nothing in the
thread moves), its rows asked when it comes into view.
-}
bodyView : Model -> Message -> List (Html Msg)
bodyView model m =
    let
        marks =
            { tags = List.map (\t -> ( t.written, t.name )) m.tags
            , refs = List.map (\r -> ( r.id, liveTitle model r )) m.refs
            , links = List.map (\l -> ( l.kind, l.key, l.title )) m.links
            }

        words text =
            if String.trim text == "" then
                []

            else
                [ Html.p [ class "av-text" ] (Text.viewLinked { thread = \id -> pathTo model (Route.Thread id), base = model.config.pageBase, who = \name -> List.filter (\t -> t.name == name) m.tags |> List.head |> Maybe.map .id } marks (String.trim text)) ]

        chart source =
            let
                name =
                    source
                        |> String.lines
                        |> List.filterMap
                            (\l ->
                                String.trim l
                                    |> String.split ":"
                                    |> (\p ->
                                            if List.head p == Just "query" then
                                                Just (String.join ":" (List.drop 1 p) |> String.trim)

                                            else
                                                Nothing
                                       )
                            )
                        |> List.head
                        |> Maybe.withDefault ""
            in
            Html.div [ class "av-msg-chart" ]
                [ Q.chart { config = model.config, now = model.now } model.chat ChatMsg source
                , Html.a [ class "av-msg-chart-open", A.href (Route.toPath model.config.pageBase (Route.Docs (Route.QueryPage name))) ] [ Html.text "Open the query" ]
                ]
    in
    chartParts m.body
        |> List.concatMap
            (\part ->
                case part of
                    Left text ->
                        words text

                    Right source ->
                        [ chart source ]
            )


{-| Whether a message draws a chart (its words hold a `chart` block, and
it is words, not a form or a form's answer): such a message's bubble takes
the whole width of the conversation's column, so the chart can be read.
-}
hasChart : Message -> Bool
hasChart m =
    m.form
        == Nothing
        && m.answersTo
        == Nothing
        && List.any
            (\part ->
                case part of
                    Right _ ->
                        True

                    Left _ ->
                        False
            )
            (chartParts m.body)


{-| A message's words split at its `chart` fences: the text between, and
each block's lines (at most three; a fence past them stays words).
-}
chartParts : String -> List (Either String String)
chartParts body =
    let
        go lines inChart charts buffer acc =
            case lines of
                [] ->
                    List.reverse
                        (if inChart then
                            Left (String.join "\n" (List.reverse buffer)) :: acc

                         else
                            Left (String.join "\n" (List.reverse buffer)) :: acc
                        )

                line :: rest ->
                    if not inChart && String.trim line == "```chart" && charts < 3 then
                        go rest True charts [] (Left (String.join "\n" (List.reverse buffer)) :: acc)

                    else if inChart && String.trim line == "```" then
                        go rest False (charts + 1) [] (Right (String.join "\n" (List.reverse buffer)) :: acc)

                    else
                        go rest inChart charts (line :: buffer) acc
    in
    go (String.lines body) False 0 [] []
        |> List.filter ((/=) (Left ""))


{-| An agent's searches in the thread (docs/client.md, "An agent's
searches"): a quiet centred line, an event and not a message. One search
says what, where and how many; neighbours are one line that counts them
and unfolds into the list. A search that found nothing is dimmed. Each
search opens in the Search Desk (`Workspace.SearchAddress.link`), with
the banner that says whose search it was. An open fold is two stops for
the keyboard, its button and its list: the rows are reached by the
arrows (`SearchLines.step`), and Enter opens the row focused.
-}
searchStepId : Int -> String
searchStepId id =
    "av-search-step-" ++ String.fromInt id


searchLineView : Model -> SearchLines.Run -> Html Msg
searchLineView model run =
    let
        -- the deployer's searches are signed "The agent" on the wire: the
        -- workspace's name for it here
        who =
            if run.first.by == "The agent" then
                Actor.deployerLabel model.config

            else
                run.first.by

        -- One sentence for a screen reader, whatever the words are drawn in.
        said =
            SearchLines.sentence who run

        when s =
            clock model.zone s.at

        opens s =
            SearchAddress.link model.config.pageBase s

        unfolded =
            model.current |> Maybe.map (\o -> Set.member run.first.id o.unfolded) |> Maybe.withDefault False

        listId =
            "av-search-steps-" ++ String.fromInt run.first.id

        -- A search's words are another's text: its direction is its own.
        bdi q =
            Html.node "bdi" [] [ Html.text q ]

        single =
            Html.span []
                [ Html.text (who ++ " searched " ++ SearchLines.where_ run.first.place ++ " for “")
                , bdi run.first.q
                , Html.text ("” · " ++ SearchLines.noun run.first.found)
                ]

        ( shown, more ) =
            SearchLines.named run

        folded =
            Html.span []
                (Html.text (who ++ " searched " ++ String.fromInt (SearchLines.count run) ++ " times: ")
                    :: List.intersperse (Html.text ", ") (List.map bdi shown)
                    ++ (if more > 0 then
                            [ Html.text (", +" ++ String.fromInt more) ]

                        else
                            []
                       )
                )

        found s =
            let
                inside =
                    [ Icon.icon "magnifying-glass" Icon.S12
                    , Html.span [ class "av-search-q" ] [ bdi s.q ]
                    , Html.span [ class "av-search-where" ] [ Html.text ("in " ++ SearchLines.where_ s.place) ]
                    , Html.span [ class "av-search-found" ] [ Html.text (SearchLines.noun s.found) ]

                    -- Its time, for a screen reader (a mouse and a finger have the tip).
                    , Html.span [ class "sr-only" ] [ Html.text (", " ++ when s) ]
                    ]
            in
            Html.li [ class "av-search-step", classList [ ( "is-none", s.found <= 0 ) ], A.attribute "data-search-event" (String.fromInt s.id) ]
                [ case opens s of
                    Just href ->
                        -- No stop of its own: the list is the one stop, the
                        -- arrows go through its rows.
                        Html.a [ class "av-search-step-row", id (searchStepId s.id), A.tabindex -1, A.href href, A.attribute "data-tip" ("Open in Search: as it is now, not as it was at " ++ when s) ]
                            (inside ++ [ Icon.icon "arrow-top-right-on-square" Icon.S12 ])

                    Nothing ->
                        -- Its time is its tip, under a mouse or a finger's tap. No
                        -- stop of its own: the list is the one stop.
                        Html.span [ class "av-search-step-row", A.attribute "data-tip" (when s) ] inside
                ]
    in
    -- Not read out as it arrives or as its count grows: the log is a live
    -- region for what people and agents say, and a search is not said.
    Html.div [ class "av-search-line", A.attribute "data-search-line" (String.fromInt run.first.id), A.attribute "aria-live" "off" ]
        (case run.rest of
            [] ->
                [ case opens run.first of
                    Just href ->
                        Html.a
                            [ class "av-search-line-btn"
                            , classList [ ( "is-none", run.first.found <= 0 ) ]
                            , A.href href
                            , id ("av-search-line-" ++ String.fromInt run.first.id)
                            , A.attribute "aria-label" said
                            , A.attribute "data-tip" ("Open in Search: as it is now, not as it was at " ++ when run.first)
                            , A.attribute "data-search-event" (String.fromInt run.first.id)
                            ]
                            [ Icon.icon "magnifying-glass" Icon.S16, single ]

                    Nothing ->
                        Html.span
                            [ class "av-search-line-btn"
                            , classList [ ( "is-none", run.first.found <= 0 ) ]
                            , A.tabindex 0
                            , A.attribute "data-tip" (when run.first)
                            , A.attribute "data-search-event" (String.fromInt run.first.id)
                            ]
                            [ Icon.icon "magnifying-glass" Icon.S16, single ]
                ]

            _ ->
                [ Html.button
                    [ A.type_ "button"
                    , class "av-search-line-btn"
                    , classList [ ( "is-none", List.all (\s -> s.found <= 0) (SearchLines.all run) ) ]
                    , A.attribute "aria-label" said
                    , A.attribute "aria-expanded"
                        (if unfolded then
                            "true"

                         else
                            "false"
                        )
                    , A.attribute "aria-controls" listId
                    , E.onClick (SearchFold run.first.id)
                    ]
                    [ Icon.icon "magnifying-glass" Icon.S16
                    , folded
                    , Icon.icon
                        (if unfolded then
                            "chevron-down"

                         else
                            "chevron-right"
                        )
                        Icon.S16
                    ]
                , if unfolded then
                    -- One stop for the keyboard, however many rows: the arrows
                    -- scroll it.
                    Html.ul
                        [ class "av-search-steps"
                        , id listId
                        , A.tabindex 0
                        , A.attribute "aria-label" (who ++ "'s searches")
                        , E.preventDefaultOn "keydown"
                            (D.map2 Tuple.pair (D.field "key" D.string) (D.at [ "target", "id" ] D.string)
                                |> D.andThen
                                    (\( key, target ) ->
                                        let
                                            from =
                                                if String.startsWith "av-search-step-" target then
                                                    String.toInt (String.dropLeft 15 target)

                                                else
                                                    Nothing

                                            go by =
                                                case SearchLines.step by from run of
                                                    Just to ->
                                                        D.succeed ( SearchStep to, True )

                                                    Nothing ->
                                                        D.fail "no row"
                                        in
                                        case key of
                                            "ArrowDown" ->
                                                go 1

                                            "ArrowUp" ->
                                                go -1

                                            -- Home and End are the list's too (left to the
                                            -- browser they scroll the thread under it).
                                            "Home" ->
                                                D.succeed ( SearchStep run.first.id, True )

                                            "End" ->
                                                D.succeed ( SearchStep (SearchLines.all run |> List.reverse |> List.head |> Maybe.map .id |> Maybe.withDefault run.first.id), True )

                                            "Enter" ->
                                                -- On the list itself Enter goes to its first row;
                                                -- on a row it is the link's own.
                                                if from == Nothing then
                                                    go 1

                                                else
                                                    D.fail "the link's"

                                            _ ->
                                                D.fail "not the list's"
                                    )
                            )
                        ]
                        (List.map found (SearchLines.all run))

                  else
                    Html.text ""
                ]
        )


{-| A doc's change in the thread: one quiet line, an event and not a
message ("The agent updated <doc>: why", "3 changes" when folded).
-}
docLineView : Model -> W.DocEvent -> Html Msg
docLineView model e =
    let
        verb =
            case e.change of
                "created" ->
                    "wrote"

                "retagged" ->
                    "retagged"

                "deleted" ->
                    "deleted"

                _ ->
                    "updated"

        doc =
            case e.title of
                Just docTitle ->
                    Text.chip model.config.pageBase "doc" e.slug docTitle

                Nothing ->
                    Html.span [ class "av-doc-line-gone" ] [ Html.text e.slug ]
    in
    Html.p [ class "av-doc-line", A.attribute "data-doc-event" (String.fromInt e.id) ]
        -- The count before the why, so a long why is what is cut (after
        -- two lines), never the count.
        ([ Icon.icon "pencil" Icon.S12
         , Html.span [ class "av-doc-line-who" ]
            [ Html.text
                (" "
                    -- the deployer's doc writes are signed "The agent" on
                    -- the wire: the workspace's name for it here
                    ++ (if e.by == "The agent" then
                            Actor.deployerLabel model.config

                        else
                            e.by
                       )
                    ++ " "
                    ++ verb
                    ++ " "
                )
            ]
         , doc
         ]
            ++ (if e.changes > 1 then
                    [ Html.span [ class "av-doc-line-count" ] [ Html.text (" · " ++ String.fromInt e.changes ++ " changes") ] ]

                else
                    []
               )
            ++ [ Html.span [ class "av-doc-line-why" ] [ Html.text (": " ++ e.why) ] ]
        )


{-| A message's reactions: a chip per kind used, its count, the reader's
own lit; pressing one is the reader's own on or off. Who reacted is the
chip's tip.
-}
reactionsView : Model -> Message -> List (Html Msg)
reactionsView model m =
    if m.reactions == [] then
        []

    else
        [ Html.div [ class "av-reacts" ]
            (List.map
                (\r ->
                    let
                        mine =
                            List.any (\p -> p.id == model.me) r.by

                        -- Eight names, then "+N": a tip stays a few lines.
                        who =
                            (r.by |> List.take 8 |> List.map (nameOf model) |> String.join ", ")
                                ++ (if List.length r.by > 8 then
                                        " +" ++ String.fromInt (List.length r.by - 8)

                                    else
                                        ""
                                   )

                        kind =
                            model.reactionKinds
                                |> List.filter (\k -> k.reaction == r.reaction)
                                |> List.head
                                |> Maybe.withDefault { reaction = r.reaction, glyph = r.reaction, label = r.reaction }
                    in
                    Html.button
                        [ A.type_ "button"
                        , class "av-react"
                        , classList [ ( "is-mine", mine ) ]
                        , A.attribute "data-reaction" r.reaction
                        , A.attribute "data-message" (String.fromInt m.id)
                        , A.attribute "aria-pressed"
                            (if mine then
                                "true"

                             else
                                "false"
                            )
                        , A.attribute "aria-label" (kind.label ++ " " ++ String.fromInt r.count ++ ": " ++ who)
                        , A.attribute "data-tip" (kind.label ++ ": " ++ who)
                        , E.onClick (React m.id r.reaction)
                        ]
                        [ Html.span [ class "av-react-glyph", A.attribute "aria-hidden" "true" ] [ Html.text kind.glyph ]
                        , Html.span [ class "av-react-n" ] [ Html.text (String.fromInt r.count) ]
                        ]
                )
                m.reactions
            )
        ]


reactButton : Model -> Message -> Html Msg
reactButton model m =
    if model.reactionKinds == [] then
        Html.text ""

    else
        Html.button
            [ A.type_ "button"
            , class "av-react-add"
            , id ("av-react-" ++ String.fromInt m.id)
            , classList [ ( "is-on", model.reacting == Just m.id ) ]
            , A.attribute "aria-label" "React"
            , A.attribute "data-tip" "React"
            , A.attribute "aria-expanded"
                (if model.reacting == Just m.id then
                    "true"

                 else
                    "false"
                )
            , E.onClick (OpenReactions m.id)
            ]
            [ Icon.icon "face-smile" Icon.S16 ]


{-| A sent review in the thread (`Review.message`): a row opens the
viewer on its cell when the grid is on the page; an older grid not
loaded here leaves the row a link to the image.
-}
reviewView : Model -> Message -> List (Html Msg)
reviewView model m =
    case m.review of
        Just review ->
            let
                shown =
                    shownImages model
            in
            [ Review.message
                { open =
                    \from imageId ->
                        if Viewer.indexOf imageId shown /= Nothing then
                            Just (ReviewItem from imageId)

                        else
                            Nothing
                , itemId = \row -> "av-review-item-" ++ String.fromInt m.id ++ "-" ++ row
                }
                (review.gridMessageId |> Maybe.andThen (\gridId -> reviewGrid gridId model))
                review
            ]

        Nothing ->
            []


{-| Under a grid, the reader's review of it (`Review.line`): in progress
with what it holds so far, or the way in. Its room is always kept, so a
draft read back from this browser moves nothing.
-}
reviewLine : Model -> Int -> W.Grid -> List (Html Msg)
reviewLine model gridId g =
    if reviewing model then
        let
            draft =
                reviewDraft gridId model
        in
        [ Review.line { open = ReviewOpen gridId False, resume = ReviewOpen gridId True } g.ask gridId (Review.tally g draft) ]

    else
        []


{-| A message's images as a table (docs/client.md, "Mock grids"): the
variants across, the pages down, each name on its axis (the variants row
and the pages column stay in view as the table scrolls), each cell a
thumbnail of fixed size (kept before it loads: nothing moves), a missing
cell drawn empty. A thumbnail opens the viewer on its cell. For who may
review it, each variant's name has its pick under it (`Review.gridPick`)
and a picked page says so on its thumbnail. A grid that asks only for a
look (`W.AsksLook`) has no pick anywhere; with one variant its header is
left out too (a name over a single column says nothing the message and
the viewer's bar do not).
-}
gridView : Model -> Int -> W.Grid -> List Image -> List (Html Msg)
gridView model gridId g images =
    let
        draft =
            reviewDraft gridId model

        variantHead v name =
            Html.th [ class "av-grid-variant", A.scope "col" ]
                [ Html.span [ class "av-grid-name" ] [ Html.text name ]
                , if reviewing model && g.ask == W.AsksPick then
                    Review.gridPick (ReviewMsg gridId) gridId g draft v

                  else
                    Html.text ""
                ]

        cellAt v p =
            g.cells
                |> List.filter (\c -> c.variant == v && c.page == p)
                |> List.head
                |> Maybe.andThen (\c -> List.filter (\i -> i.id == c.imageId) images |> List.head)
    in
    [ Html.div [ class "av-grid-wrap" ]
        [ Html.table [ class "av-grid", classList [ ( "is-look", g.ask == W.AsksLook ) ] ]
            [ if g.ask == W.AsksLook && List.length g.variants < 2 then
                Html.text ""

              else
                Html.thead []
                    [ Html.tr []
                        (Html.th [ class "av-grid-corner", A.scope "col" ] []
                            :: List.indexedMap variantHead g.variants
                        )
                    ]
            , Html.tbody []
                (List.indexedMap
                    (\p page ->
                        Html.tr []
                            (Html.th [ class "av-grid-page", A.scope "row" ] [ Html.text page ]
                                :: List.indexedMap
                                    (\v variant ->
                                        Html.td [ class "av-grid-cell" ]
                                            [ case cellAt v p of
                                                Just img ->
                                                    let
                                                        picked =
                                                            (Review.markOf img.id draft).picked
                                                    in
                                                    Html.button
                                                        [ A.type_ "button"
                                                        , class "av-grid-thumb"
                                                        , classList [ ( "is-picked", picked ) ]
                                                        , id ("av-thumb-" ++ String.fromInt img.id)
                                                        , A.attribute "aria-label"
                                                            ("View "
                                                                ++ variant
                                                                ++ ", "
                                                                ++ page
                                                                ++ (if picked then
                                                                        ", picked"

                                                                    else
                                                                        ""
                                                                   )
                                                            )
                                                        , A.attribute "data-tip" (variant ++ " · " ++ page)
                                                        , E.onClick (OpenImage img.id)
                                                        ]
                                                        [ Html.img [ A.src img.url, A.alt "", A.attribute "loading" "lazy", A.attribute "decoding" "async" ] []
                                                        , Html.span [ class "av-grid-check", A.attribute "aria-hidden" "true" ] [ Icon.icon "check" Icon.S12 ]
                                                        ]

                                                Nothing ->
                                                    Html.span [ class "av-grid-empty", A.attribute "aria-label" ("No " ++ variant ++ " for " ++ page) ] []
                                            ]
                                    )
                                    g.variants
                            )
                    )
                    g.pages
                )
            ]
        ]
    ]


{-| A message's (or a card's) images. One is a box of its own shape
(`thumbSize`); several are a grid of square boxes, two across on a phone
and up to four from 640px (`.av-images.is-grid`). Every box is reserved
before its image loads, so the thread never shifts; a tall sheet shows
its top, and the whole of it is the viewer's. A press opens the viewer
on it (`OpenImage`, by id; the id `av-thumb-<id>` takes the focus back
when it closes).
-}
imagesView : Int -> List Image -> List (Html Msg)
imagesView box images =
    let
        thumb size img =
            Html.button
                ([ A.type_ "button"
                 , class "av-thumb"
                 , id ("av-thumb-" ++ String.fromInt img.id)
                 , A.attribute "aria-label" "View image"
                 , A.attribute "data-tip" "View"
                 , E.onClick (OpenImage img.id)
                 ]
                    ++ (case size of
                            Just ( w, h ) ->
                                [ A.style "width" (String.fromInt w ++ "px")
                                , A.style "aspect-ratio" (String.fromInt w ++ " / " ++ String.fromInt h)
                                ]

                            Nothing ->
                                []
                       )
                )
                [ Html.img [ A.src img.url, A.alt "", A.width img.width, A.height img.height, A.attribute "loading" "lazy", A.attribute "decoding" "async" ] [] ]
    in
    case images of
        [] ->
            []

        [ img ] ->
            [ Html.div [ class "av-images" ] [ thumb (Just (thumbSize box img)) img ] ]

        _ ->
            [ Html.div [ class ("av-images is-grid is-n" ++ String.fromInt (min 4 (List.length images))) ]
                (List.map (thumb Nothing) images)
            ]


{-| A lone image's box: its own shape, fitted inside a square of `side`
pixels (never larger than it is), never lower than a third of the side,
and never narrower than 9:16, so a tall phone screenshot or a mock sheet
is a sensible card showing its top, not a column. The box is reserved
before the image loads, so nothing moves.
-}
thumbSize : Int -> Image -> ( Int, Int )
thumbSize side img =
    let
        w =
            toFloat (max 1 img.width)

        h =
            toFloat (max 1 img.height)

        scale =
            List.minimum [ 1, toFloat side / w, toFloat side / h ] |> Maybe.withDefault 1

        floor_ =
            toFloat side / 3

        high =
            max floor_ (h * scale)
    in
    ( round (max (high * 9 / 16) (max floor_ (w * scale))), round high )


pendingView : Model -> Pending -> Html Msg
pendingView model p =
    Html.div [ class "av-group is-mine is-pending", classList [ ( "is-failed", p.failed ) ] ]
        [ Html.div [ class "av-group-body" ]
            [ Html.div [ class "av-msg is-new" ]
                ((if p.text == "" then
                    []

                  else
                    [ Html.p [ class "av-text" ] (Text.view p.text) ]
                 )
                    ++ (if p.urls == [] then
                            []

                        else
                            [ Html.div [ class "av-images", classList [ ( "is-many", List.length p.urls > 1 ) ] ]
                                (List.map (\u -> Html.span [ class "av-thumb is-local" ] [ Html.img [ A.src u, A.alt "" ] [] ]) p.urls)
                            ]
                       )
                )
            , Html.div [ class "av-sending" ]
                (if p.failed then
                    [ Html.span [ class "av-failed-words" ] [ Html.text (Maybe.withDefault "Not sent." model.notice) ]
                    , Html.button
                        [ A.type_ "button"
                        , class "av-link-btn"
                        , E.onClick (Retry p.ref)

                        -- as the send button: the press leaves the caret in the box
                        , E.preventDefaultOn "pointerdown" (D.succeed ( Ignore, True ))
                        , E.preventDefaultOn "mousedown" (D.succeed ( Ignore, True ))
                        ]
                        [ Html.text "Retry" ]
                    , Html.button
                        [ A.type_ "button"
                        , class "av-link-btn is-quiet"
                        , E.onClick (Discard p.ref)
                        , E.preventDefaultOn "pointerdown" (D.succeed ( Ignore, True ))
                        , E.preventDefaultOn "mousedown" (D.succeed ( Ignore, True ))
                        ]
                        [ Html.text "Discard" ]
                    ]

                 else
                    [ Html.text "Sending" ]
                )
            ]
        ]


{-| A builder's handover: the work of the thread given to the deploying
agent, a quiet block in the thread: who handed it over, the ref it names
(one line, cut), and its words. Information, never an approval: only an
owner's tap on a card approves.
-}
handoverView : Model -> Message -> Html Msg
handoverView model m =
    let
        who =
            case m.author of
                Agent a ->
                    Actor.sentence (Actor.agentName model.config a)

                Person p ->
                    p.name
    in
    Html.div
        [ class "av-handover"
        , msgId m
        , classList [ ( "is-new", Set.member m.id model.arrived ), ( "is-found", isFound model m ) ]
        , id ("av-handover-" ++ String.fromInt m.id)
        ]
        [ Html.p [ class "av-handover-head" ]
            [ Html.span [ class "av-handover-words" ]
                [ Html.span [ class "av-handover-who" ] [ Html.text who ]
                , Html.text " handed this to the deploying agent"
                ]
            , Html.span [ class "av-time" ] [ Html.text (clock model.zone m.at) ]
            ]
        , case m.handoverRef of
            Just ref ->
                Html.p [ class "av-handover-ref", A.attribute "data-tip" ref ] [ Html.code [] [ Html.text ref ] ]

            Nothing ->
                Html.text ""
        , Html.p [ class "av-handover-body" ] (Text.view m.body)
        ]


{-| The release card: what the agent asks to ship, an owner's two
buttons (busy while the answer is on its way; a second tap does nothing;
every owner has them, and the first tap answers for all), a member's
"Waiting for <the owner's name>" (`Config.ownerName`, given only while
there is exactly one owner; else "Waiting for an owner"), and once
answered the stamp: who answered, and when ("Approved by", "Held by").
Approved is not shipped: a deploy's card (the server's `deploy`) reads
"Shipping · approved by <name>" until a release of its commit is
recorded, then "Live in <version> · approved by <name>", a link to the
releases. The state leads, so a narrow card cuts the name, never the
state; one line in every state, so the card does not move.
-}
cardView : Model -> Message -> Html Msg
cardView model m =
    case m.card of
        Nothing ->
            Html.text ""

        Just card ->
            let
                busy =
                    model.answering == Just m.id

                owner =
                    model.role == "owner"
            in
            Html.article
                [ class "av-card"
                , msgId m
                , classList [ ( "is-new", Set.member m.id model.arrived ), ( "is-" ++ card.state, True ), ( "is-picked", model.reacting == Just m.id ), ( "is-found", isFound model m ) ]
                , id ("av-card-" ++ String.fromInt m.id)
                ]
                ([ Html.div [ class "av-card-top" ]
                    [ Html.span [ class "av-card-eyebrow" ] [ Icon.icon "rocket-launch" Icon.S16, Html.text "SHIP" ]
                    , Html.span [ class "av-card-top-end" ]
                        [ reactButton model m
                        , Html.span [ class "av-time" ] [ Html.text (clock model.zone m.at) ]
                        ]
                    ]
                 , Html.h3 [ class "av-card-title" ] [ Html.text card.title ]
                 , -- What the tap authorises: the ref names the exact
                   -- commit. Whole where it fits (and selectable), cut in
                   -- the middle where it does not; whole in the tip.
                   Html.p [ class "av-card-ref", A.attribute "data-tip" card.ref ]
                    [ Html.span [ class "av-ref-full" ] [ Html.text card.ref ]
                    , Html.span [ class "av-ref-short", A.attribute "aria-hidden" "true" ] [ Html.text (middleCut 26 card.ref) ]
                    ]
                 , if m.body == "" then
                    Html.text ""

                   else
                    Html.p [ class "av-card-body" ] (Text.view m.body)
                 , Html.div [ class "av-card-images" ] (imagesView 200 m.images)
                 , Html.div [ class "av-card-foot" ]
                    (case card.state of
                        "pending" ->
                            if owner then
                                [ Html.button
                                    [ A.type_ "button", class "av-ship", id ("av-ship-" ++ String.fromInt m.id), A.disabled (model.answering /= Nothing), classList [ ( "is-busy", busy ) ], E.onClick (Answer m.id True) ]
                                    [ Html.text "Ship it" ]
                                , Html.button
                                    [ A.type_ "button", class "av-hold", id ("av-hold-" ++ String.fromInt m.id), A.disabled (model.answering /= Nothing), E.onClick (Answer m.id False) ]
                                    [ Html.text "Not yet" ]
                                ]

                            else
                                [ Html.p [ class "av-card-wait" ] [ Html.text ("Waiting for " ++ Maybe.withDefault "an owner" model.config.ownerName) ] ]

                        "withdrawn" ->
                            -- Taken back by the agent: nothing to answer.
                            [ Html.p [ class "av-stamp is-withdrawn" ]
                                [ Icon.icon "minus-circle" Icon.S20
                                , Html.text
                                    ("Withdrawn"
                                        ++ (case card.withdrawnAt of
                                                Just at ->
                                                    " · " ++ clock model.zone at

                                                Nothing ->
                                                    ""
                                           )
                                    )
                                ]
                            ]

                        state ->
                            let
                                who =
                                    Maybe.withDefault "an owner" card.answeredBy
                                        ++ (case card.answeredAt of
                                                Just at ->
                                                    " · " ++ clock model.zone at

                                                Nothing ->
                                                    ""
                                           )

                                words content =
                                    Html.span [ class "av-stamp-words" ] content
                            in
                            case ( state, card.deploy, card.liveIn ) of
                                ( "approved", True, Just version ) ->
                                    -- A release of its commit is recorded: live.
                                    [ Html.a [ class "av-stamp is-live", A.href (pathTo model (Route.Release version)) ]
                                        [ Icon.icon "rocket-launch" Icon.S20
                                        , words
                                            [ Html.span [ class "av-stamp-live" ] [ Html.text ("Live in " ++ version) ]
                                            , Html.text (" · approved by " ++ who)
                                            ]
                                        , Actor.chip Actor.Person
                                        ]
                                    ]

                                ( "approved", True, Nothing ) ->
                                    -- Approved is not shipped: the deploy starts
                                    -- at the tap and lands when its release is
                                    -- recorded (`live_in`, pushed on `card`).
                                    [ Html.p [ class "av-stamp is-shipping" ]
                                        [ Html.span [ class "av-stamp-spin", A.attribute "aria-hidden" "true" ] []
                                        , words [ Html.text ("Shipping · approved by " ++ who) ]
                                        , Actor.chip Actor.Person
                                        ]
                                    ]

                                ( "approved", _, _ ) ->
                                    [ Html.p [ class "av-stamp" ]
                                        [ Icon.icon "check-circle" Icon.S20, words [ Html.text ("Approved by " ++ who) ], Actor.chip Actor.Person ]
                                    ]

                                _ ->
                                    [ Html.p [ class "av-stamp is-held" ]
                                        [ Icon.icon "pause-circle" Icon.S20, words [ Html.text ("Held by " ++ who) ], Actor.chip Actor.Person ]
                                    ]
                    )
                 ]
                    ++ reactionsView model m
                )


{-| A long value cut in its middle, its start and end kept: "deploy-1a2b3c…7d8e9f".
-}
middleCut : Int -> String -> String
middleCut most value =
    if String.length value <= most then
        value

    else
        let
            head =
                (most - 1) // 2 + 3

            tail =
                most - 1 - head
        in
        String.left head value ++ "…" ++ String.right tail value


jumpView : Model -> Html Msg
jumpView model =
    Html.button
        [ A.type_ "button"
        , class "av-jump"
        , classList [ ( "is-on", model.below > 0 ) ]
        , A.attribute "aria-hidden"
            (if model.below > 0 then
                "false"

             else
                "true"
            )
        , A.tabindex
            (if model.below > 0 then
                0

             else
                -1
            )
        , E.onClick Jump
        ]
        [ Html.text
            (if model.below == 1 then
                "1 new message"

             else
                String.fromInt model.below ++ " new messages"
            )
        , Icon.icon "arrow-down" Icon.S16
        ]


footView : Model -> Html Msg
footView model =
    let
        ( fromAgent, list ) =
            chips model

        ready =
            String.trim model.draft /= "" || model.attachments /= []

        -- With the keyboard up the foot gives the thread room
        -- (`Workspace.Composer`): the box grows only so far, the chips
        -- go, and on a phone on its side the thread's head and the
        -- foot's line go too (never while the thread is being renamed)
        -- and the images waiting are drawn small.
        tight =
            not (Composer.head model.seen images) && model.renaming == Nothing

        images =
            model.attachments /= []
    in
    Html.footer [ class "av-foot", id "av-foot", classList [ ( "is-tight", tight ) ] ]
        [ -- The pill floats just over the foot, whatever its height.
          jumpView model
        , reactPicker model
        , footLine model
        , Html.div
            [ class "av-chips"
            , classList [ ( "is-replies", fromAgent ), ( "is-away", not (Composer.chips model.seen) ) ]
            , A.attribute "role" "group"
            , A.attribute "aria-label"
                (if fromAgent then
                    "Quick replies"

                 else
                    "Shortcuts"
                )
            ]
            (List.map
                (\c ->
                    Html.button
                        [ A.type_ "button"
                        , class "av-chip"
                        , classList [ ( "is-attach", c.action == "attach" ) ]
                        , E.onClick (PressedShortcut c)
                        ]
                        (if c.action == "attach" then
                            [ Icon.icon "camera" Icon.S16, Html.text c.label ]

                         else
                            [ Html.text c.label ]
                        )
                )
                list
            )

        -- Where the camera took its picture: sent under the words, one
        -- line that never wraps (the whole of it is its tooltip), and an
        -- × to leave it out
        , case model.context of
            Just line ->
                Html.div [ class "av-context", id "av-context" ]
                    [ Icon.icon "map-pin" Icon.S16
                    , Html.span [ class "av-context-text", A.attribute "data-tip" line ] [ Html.text line ]
                    , Html.button [ A.type_ "button", class "av-context-x", id "av-context-x", A.attribute "aria-label" "Leave out where it was taken", E.onClick DropContext ]
                        [ Icon.icon "x-mark" Icon.S12 ]
                    ]

            Nothing ->
                Html.text ""
        , if model.attachments == [] then
            Html.text ""

          else
            Html.div [ class "av-attachments" ]
                (List.indexedMap
                    (\i a ->
                        Html.span [ class "av-attachment" ]
                            [ if a.url == "" then
                                Html.span [ class "av-attachment-blank" ] []

                              else
                                Html.img [ A.src a.url, A.alt "" ] []
                            , Html.button [ A.type_ "button", class "av-attachment-x", A.attribute "aria-label" "Remove image", E.onClick (Unattach i) ]
                                [ Icon.icon "x-mark" Icon.S12 ]
                            ]
                    )
                    model.attachments
                )
        , case model.notice of
            Just words ->
                if List.any .failed (pendingHere model) then
                    Html.text ""

                else
                    Html.p [ class "av-notice" ] [ Html.text words ]

            Nothing ->
                Html.text ""
        , Html.form [ class "av-composer", E.onSubmit (Composed True) ]
            [ Html.button [ A.type_ "button", class "av-icon-btn av-attach", id "av-attach", A.attribute "data-tip" "Add images", A.attribute "aria-label" "Add images", E.onClick Pick ]
                [ Icon.icon "photo" Icon.S20 ]
            , -- The words' box and its picker, which floats over it, its
              -- left edge on the box's, never wider than it.
              Html.div [ class "av-input-box" ]
                [ Html.textarea
                    [ id "av-input"
                    , class "av-input"
                    , A.placeholder "Message"
                    , A.value model.draft
                    , A.rows (clamp 1 6 (List.length (String.lines model.draft)))
                    , A.attribute "enterkeyhint" (Composer.enterHint model.seen)
                    , A.style "max-height"
                        (if model.seen.room > 0 then
                            String.fromInt (Composer.cap model.seen images) ++ "px"

                         else
                            ""
                        )
                    , A.attribute "aria-label" "Message"
                    , E.onInput (DraftChanged (draftPlace model))
                    , E.preventDefaultOn "keydown" (composerKeys model)
                    , E.preventDefaultOn "paste" pastedImages
                    ]
                    []
                , mentionView model
                ]
            , Html.button
                [ A.type_ "submit"
                , class "av-send"
                , id "av-send"
                , classList [ ( "is-ready", ready ) ]
                , A.attribute "aria-label" "Send"
                , A.attribute "data-tip" "Send"

                -- A press does not take the caret out of the box (the
                -- click still sends): a phone's keyboard stays up.
                , E.preventDefaultOn "pointerdown" (D.succeed ( Ignore, True ))
                , E.preventDefaultOn "mousedown" (D.succeed ( Ignore, True ))
                ]
                [ Icon.icon "arrow-up" Icon.S20 ]
            ]
        ]


{-| One line over the chips, always there so nothing moves: who else is
typing in the thread (their names and three dots), and, once the words tag
someone, that the message is an aside the agent will not see.
-}
footLine : Model -> Html Msg
footLine model =
    let
        aside =
            Text.tagged model.people model.draft /= []
    in
    Html.div [ class "av-foot-line" ]
        [ Html.span [ class "av-typing", id "av-typing", classList [ ( "is-on", model.typing /= [] ) ], A.attribute "aria-live" "polite" ]
            (if model.typing == [] then
                []

             else
                [ Html.span [ class "av-typing-dots", A.attribute "aria-hidden" "true" ] [ Html.i [] [], Html.i [] [], Html.i [] [] ]
                , Html.span [ class "av-typing-words" ] [ Html.text (typingWords (List.map .name model.typing)) ]
                ]
            )
        , Html.span [ class "av-aside-warn", id "av-aside-warn", classList [ ( "is-on", aside ) ] ]
            (if aside then
                [ Html.text "Aside · the agent won't see this" ]

             else
                []
            )
        ]


{-| The composer's picker, floating just over the words' box while a tag
(`@`) or a thread reference (`#`) is typed at the end of the words: the
people, or the threads (an archived one says so). A tap (or Enter or Tab
on the chosen one; the arrows choose) puts `@<name>` or `#<id>` in. The
words' box keeps the focus.
-}
mentionView : Model -> Html Msg
mentionView model =
    case pickChoices model of
        [] ->
            Html.text ""

        choices ->
            let
                threads =
                    List.any
                        (\c ->
                            case c of
                                ChooseThread _ ->
                                    True

                                ChooseLink _ ->
                                    True

                                ChoosePerson _ ->
                                    False
                        )
                        choices
            in
            Html.ul
                [ class "av-mentions"
                , classList [ ( "is-threads", threads ) ]
                , id "av-mentions"
                , A.attribute "role" "listbox"
                , A.attribute "aria-label"
                    (if threads then
                        "Threads to reference"

                     else
                        "People to tag"
                    )
                ]
                (List.indexedMap
                    (\i c ->
                        Html.li [ A.attribute "role" "presentation" ]
                            [ Html.button
                                [ A.type_ "button"
                                , class "av-mention"
                                , classList [ ( "is-at", i == model.mentionAt ) ]
                                , A.attribute "role" "option"
                                , A.attribute "aria-selected"
                                    (if i == model.mentionAt then
                                        "true"

                                     else
                                        "false"
                                    )
                                , E.preventDefaultOn "mousedown" (D.succeed ( Ignore, True ))
                                , E.onClick (choose c)
                                ]
                                (case c of
                                    ChoosePerson p ->
                                        [ personAv Person.S20 model p
                                        , Html.span (class "av-mention-name" :: Person.hovers { id = p.id, name = p.name }) [ Html.text p.name ]
                                        , Person.spoken (faces model { id = p.id, name = p.name, photo = Nothing })
                                        ]

                                    ChooseLink ( kind, key, named ) ->
                                        [ Html.span [ class "av-mention-hash", A.attribute "aria-hidden" "true" ] [ Html.text "#" ]
                                        , Html.span [ class "av-mention-name", A.attribute ("data-" ++ kind) key ] [ Html.text named ]
                                        , Html.span [ class "av-mention-note" ]
                                            [ Html.text
                                                (case kind of
                                                    "view" ->
                                                        "View"

                                                    "query" ->
                                                        "Query"

                                                    _ ->
                                                        "Doc"
                                                )
                                            ]
                                        ]

                                    ChooseThread t ->
                                        [ Html.span [ class "av-mention-hash", A.attribute "aria-hidden" "true" ] [ Html.text "#" ]
                                        , Html.span [ class "av-mention-name", A.attribute "data-thread" (String.fromInt t.id) ] [ Html.text t.title ]
                                        , if t.archived then
                                            Html.span [ class "av-mention-note" ] [ Html.text "Archived" ]

                                          else
                                            Html.text ""
                                        ]
                                )
                            ]
                    )
                    choices
                )


{-| The reactions, floating over the composer for the message whose control
was pressed (that message is outlined): the server's set, the reader's own
lit; a tap is the reader's own on or off. A clear layer under it, a tap
beside it or Escape closes it.
-}
reactPicker : Model -> Html Msg
reactPicker model =
    case model.reacting of
        Just messageId ->
            let
                mine reaction =
                    model.current
                        |> Maybe.map .messages
                        |> Maybe.withDefault []
                        |> List.filter (\m -> m.id == messageId)
                        |> List.concatMap .reactions
                        |> List.any (\r -> r.reaction == reaction && List.any (\p -> p.id == model.me) r.by)
            in
            Html.div [ class "av-react-layer" ]
                [ Html.div [ class "av-react-scrim", E.onClick CloseReactions ] []
                , Html.div [ class "av-react-pick", id "av-react-pick", A.attribute "role" "group", A.attribute "aria-label" "React" ]
                    (List.map
                        (\k ->
                            Html.button
                                [ A.type_ "button"
                                , class "av-react-choice"
                                , classList [ ( "is-mine", mine k.reaction ) ]
                                , A.attribute "data-reaction" k.reaction
                                , A.attribute "aria-label" k.label
                                , A.attribute "data-tip" k.label
                                , E.onClick (React messageId k.reaction)
                                ]
                                [ Html.text k.glyph ]
                        )
                        model.reactionKinds
                    )
                ]

        Nothing ->
            Html.text ""


{-| The composer's keys: while the picker is up (`@` or `#`), the arrows
choose, Enter or Tab puts the choice in and Escape puts the picker away;
otherwise as `enterSends`.
-}
composerKeys : Model -> D.Decoder ( Msg, Bool )
composerKeys model =
    case pickChoices model of
        [] ->
            enterSends

        choices ->
            let
                chosen =
                    case List.drop model.mentionAt choices of
                        c :: _ ->
                            ( choose c, True )

                        [] ->
                            ( Ignore, False )
            in
            D.map2
                (\key composing ->
                    if composing then
                        ( Ignore, False )

                    else
                        case key of
                            "ArrowDown" ->
                                ( MentionMove 1, True )

                            "ArrowUp" ->
                                ( MentionMove -1, True )

                            "Enter" ->
                                chosen

                            "Tab" ->
                                chosen

                            "Escape" ->
                                ( MentionShut, True )

                            _ ->
                                ( Ignore, False )
                )
                (D.field "key" D.string)
                (D.oneOf [ D.field "isComposing" D.bool, D.succeed False ])


{-| Enter sends on a desktop (Shift+Enter is a new line); on a touch
screen Enter is a new line and the button sends (`workspace.js` marks the
pointer on the root).
-}
enterSends : D.Decoder ( Msg, Bool )
enterSends =
    D.map4
        (\key shift composing pointer ->
            if key == "Enter" && not shift && not composing && pointer /= "coarse" then
                ( Composed True, True )

            else
                ( Ignore, False )
        )
        (D.field "key" D.string)
        (D.oneOf [ D.field "shiftKey" D.bool, D.succeed False ])
        (D.oneOf [ D.field "isComposing" D.bool, D.succeed False ])
        (D.oneOf [ D.at [ "target", "ownerDocument", "documentElement", "dataset", "pointer" ] D.string, D.succeed "fine" ])


{-| An image on the clipboard is attached (and not pasted as text); a
paste of words goes on as ever.
-}
pastedImages : D.Decoder ( Msg, Bool )
pastedImages =
    D.at [ "clipboardData", "files" ] (D.list File.decoder)
        |> D.map
            (\files ->
                case files of
                    f :: more ->
                        ( Picked f more, True )

                    [] ->
                        ( Ignore, False )
            )


{-| The image viewer over the page (`Workspace.Viewer`): every image of
the thread, from the one pressed.
-}
viewerView : Model -> Html Msg
viewerView model =
    case model.viewer of
        Just imageId ->
            let
                shown =
                    shownImages model
            in
            case Viewer.indexOf imageId shown of
                Just at ->
                    Viewer.view
                        { shown = shown
                        , at = at
                        , loaded = model.viewerLoaded
                        , failed = model.viewerFailed
                        , stages = model.viewerStages
                        , chosen = model.viewerChosen
                        , stagedMsg = ViewerStaged
                        , setMode = \mode -> ViewerMode mode Nothing
                        , close = CloseImage
                        , step = ViewerStep
                        , loadedMsg = ViewerLoaded
                        , failedMsg = ViewerFailed
                        , tab = ViewerFocus
                        , move = ViewerMove
                        , jump = ViewerJump
                        , mapOpen = model.viewerMap
                        , openMap = ViewerMap
                        , review =
                            if reviewing model then
                                Just
                                    { draft = \gridId -> reviewDraft gridId model
                                    , tray = model.reviewTray
                                    , toMsg = ReviewMsg
                                    , openTray = ReviewTray
                                    , go = ReviewGo
                                    , noting = notingCompact model
                                    , noted = ReviewNoting
                                    , noteLeft = ReviewNoteLeft
                                    , noteDone = ReviewNoteDone
                                    , noteCancel = ReviewNoteCancel
                                    }

                            else
                                Nothing
                        }

                Nothing ->
                    Html.text ""

        Nothing ->
            Html.text ""


{-| What was asked to be changed and was not, and why, when this is that answer:
for a page that is gone by then (`receive`).
-}
lost : Msg -> Maybe String
lost msg =
    case msg of
        Sent _ r ->
            Api.lost "a message was not sent" r

        Answered _ r ->
            Api.lost "a card was not answered" r

        Renamed r ->
            Api.lost "a thread was not renamed" r

        Archived r ->
            Api.lost "a thread was not archived" r

        Unarchived r ->
            Api.lost "a thread was not unarchived" r

        Moved r ->
            Api.lost "a message was not moved" r

        Reacted r ->
            Api.lost "a reaction was not added" r

        FormSent _ r ->
            Api.lost "your answers were not sent" r

        ReviewSent _ r ->
            Api.lost "your review was not sent" r

        PinSaid on r ->
            Api.lost
                (if on then
                    "a pin was not put on"

                 else
                    "a pin was not taken off"
                )
                r

        DocsMsg m ->
            Docs.lost m

        TeamMsg m ->
            Team.lost m

        SkillsMsg m ->
            Skills.lost m

        SettingsMsg m ->
            Settings.lost m

        _ ->
            Nothing


owned : Maybe Composer.Place -> Model -> Model
owned for model =
    case for of
        Just at ->
            own (Composer.placeId at) model

        Nothing ->
            model


{-| The new thread's box when a thread is started about a search: the
search's words, then whatever the box already held, a blank line between.
-}
about : String -> String -> String
about words held =
    if String.startsWith words held then
        held

    else if Composer.keep held == "" then
        words

    else
        Composer.took { box = words, kept = held }
