module Workspace.Api exposing
    ( Activity
    , AgentRef
    , ArchiveBy
    , ArchiveCard
    , Ask(..)
    , Author(..)
    , Card
    , DocEvent
    , Finding
    , Form
    , FormAnswer
    , FormQuestion
    , FoundThread
    , Grid
    , Image
    , Link
    , Listing
    , Message
    , Named
    , PostEncoding(..)
    , Preview
    , Reaction
    , ReactionKind
    , Reactions
    , Record
    , RecordEvent
    , Review
    , ReviewItem
    , Shortcut
    , Someone
    , Status
    , Tag
    , Thread
    , ThreadAgent
    , ThreadPage
    , ThreadRef
    , Typing
    , activityDecoder
    , answer
    , archive
    , archiveAsk
    , archiveCardDecoder
    , archiveTap
    , authorDecoder
    , deployer
    , docEventDecoder
    , fetchAll
    , fetchArchived
    , fetchThread
    , fetchThreads
    , findThreads
    , findingDecoder
    , formDecoder
    , linkDecoder
    , listingDecoder
    , markRead
    , messageDecoder
    , moveThread
    , pin
    , post
    , postEncoding
    , postJson
    , react
    , reactionsDecoder
    , recordDecoder
    , recordEventDecoder
    , rename
    , saveRecord
    , someoneDecoder
    , statusEventDecoder
    , threadDecoder
    , typingDecoder
    , unarchive
    )

{-| The Workspace's people's doors, under `Config.apiBase`
(`/papi/workspace` by default): the threads, a thread's messages, posting
(words alone as JSON, with images multipart), reading, renaming,
archiving, and an owner's answer to a card. Every door is a
role-holder's; for anyone else each answers 404, which the page draws as
the unknown page (`Workspace.Page.NotFound`).

The decoders read the server's JSON as it is: the wire format is the
server half's, unchanged.

-}

import File exposing (File)
import Http
import Json.Decode as D exposing (Decoder)
import Json.Encode as E
import Url
import Workspace.Config exposing (Config)
import Workspace.Http as Api
import Workspace.SearchLines as SearchLines


{-| An agent's status line. `agent`: the builder that set it (`Nothing`:
the deployer).
-}
type alias Status =
    { state : String
    , text : String
    , expiresAt : Int
    , agent : Maybe ThreadAgent
    }


type alias Thread =
    { id : Int
    , title : String
    , lastMessageMs : Int
    , lastMessageId : Int
    , unread : Int
    , status : Maybe Status
    , needsYou : Bool
    , preview : Maybe Preview
    , archived : Bool
    , agent : Maybe ThreadAgent
    , startedBy : Maybe String
    , starterAgent : Maybe ThreadAgent

    -- People's list only (0, 0, [] elsewhere): the thread's texts and
    -- cards, the releases that name it, who has written in it
    , messages : Int
    , releases : Int
    , participants : List Named

    -- The reader pinned it for themselves (people's list, and a thread's
    -- answer); nobody else's
    , pinned : Bool
    }


{-| A builder (someone's own agent): its id, its name and whether its loop
is checking in (`online`). As a thread's `agent`, the one that owns it
(`Nothing`: the deployer, the Workspace's main agent); as its
`starterAgent`, the active builder of the person who started it (whom a
move to "their agent" names).
-}
type alias ThreadAgent =
    { id : Int
    , name : String
    , online : Bool
    }


{-| A thread's newest message as the list shows it: who (the agent, or a
person's name), its first words (a card's title), how many images, and for
a card or an answer the card's state.
-}
type alias Preview =
    { agent : Bool
    , authorId : Maybe String
    , name : String
    , text : String
    , images : Int
    , card : Maybe String
    }


type Author
    = Person { id : String, name : String, role : Maybe String }
    | Agent AgentRef


{-| Which agent wrote: `id` is `Nothing` for the deployer (named "Agent"),
a builder's id otherwise, its name the server's.
-}
type alias AgentRef =
    { id : Maybe Int
    , name : String
    }


{-| The deployer, as its messages name it.
-}
deployer : AgentRef
deployer =
    { id = Nothing, name = "Agent" }


type alias Card =
    { title : String
    , ref : String
    , state : String
    , answeredBy : Maybe String
    , answeredAt : Maybe Int
    , withdrawnAt : Maybe Int
    , deploy : Bool
    , liveIn : Maybe String
    }


type alias Image =
    { id : Int
    , url : String
    , width : Int
    , height : Int
    }


{-| A message. `aside`: it tags someone, so it is people's alone (the
agent never reads it); `tags`: whom, their name now, and the tag as it was
written; `reactions`: people's, in the set's order; `refs`: the threads
its words reference (`#12`) that exist, each titled as it is now.
`handoverRef`: a builder's handover (`kind` "handover"), the work it names.
-}
type alias Message =
    { id : Int
    , threadId : Int
    , kind : String
    , author : Author
    , body : String
    , replies : List String
    , card : Maybe Card
    , images : List Image
    , at : Int
    , clientRef : Maybe String
    , aside : Bool
    , tags : List Tag
    , reactions : List Reaction
    , refs : List ThreadRef
    , handoverRef : Maybe String
    , links : List Link

    -- A form of questions the agent asked with this message; the form a
    -- person's message answers (docs/client.md, "Questions in the chat").
    , form : Maybe Form
    , answersTo : Maybe Int

    -- Its images as a table of variants by pages (docs/client.md, "Mock grids").
    , grid : Maybe Grid

    -- A person's review of a grid, carried by this message (docs/client.md,
    -- "A review of a grid").
    , review : Maybe Review

    -- The thread's archive card, drawn on this message; the card this
    -- person's message answered (docs/client.md, "The archive card").
    , archive : Maybe ArchiveCard
    , archiveTap : Maybe Int
    }


{-| The archive card (docs/api.md, "The archive card"): its state
(`checking`, `ready`, `not_ready`; closed: `archived`, `kept`, `cancelled`,
`withdrawn`), the message it stands on (`at`, which a tap names), who
asked (Nothing: the agent offered it) and when, the agent's summary and
questions or what is still open, the releases recorded from the thread,
and whose tap closed it. Never an approval.
-}
type alias ArchiveCard =
    { id : Int
    , state : String
    , at : Int
    , askedBy : Maybe Named
    , askedMs : Int
    , summary : Maybe String
    , questions : List String
    , open : List String
    , releases : List String
    , answeredBy : Maybe ArchiveBy
    , closedMs : Maybe Int
    , threadArchived : Bool
    }


{-| Who archived, or wrote a record: their name and the role they held.
-}
type alias ArchiveBy =
    { name : String
    , role : Maybe String
    }


{-| A thread's record: when it was archived (Nothing: it is open) and by
whom (Nothing: with the bar's plain button), its summary and the
questions it answers, who wrote them, the releases recorded from it and
its count of messages.
-}
type alias Record =
    { archivedMs : Maybe Int
    , archivedBy : Maybe ArchiveBy
    , summary : Maybe String
    , questions : List String
    , written : Maybe Written
    , releases : List String
    , messages : Int
    }


{-| Who wrote a record's summary and questions (`by`: "person" or
"agent"), and when: `atMs` is what a save of them names, so that one made
from an older record is refused.
-}
type alias Written =
    { by : String
    , name : String
    , atMs : Maybe Int
    }


{-| The thread channel's `record`: a thread's record as it is now.
-}
type alias RecordEvent =
    { threadId : Int
    , record : Maybe Record
    }


{-| A person's review of a mock grid: the grid's message (Nothing once it
is gone), the comment on the whole, each cell marked, and what the grid
asked (a pick once the grid is gone).
-}
type alias Review =
    { gridMessageId : Maybe Int
    , comment : Maybe String
    , items : List ReviewItem
    , ask : Ask
    }


{-| One cell of a review: its variant and page (their indexes and their
names as they were), its image (Nothing once the file is gone), whether
it was picked, and the note.
-}
type alias ReviewItem =
    { variant : Int
    , page : Int
    , variantName : String
    , pageName : String
    , image : Maybe Image
    , picked : Bool
    , note : Maybe String
    }


reviewDecoder : Decoder Review
reviewDecoder =
    D.map4 Review
        (D.oneOf [ D.field "grid_message_id" (D.nullable D.int), D.succeed Nothing ])
        (D.oneOf [ D.field "comment" (D.nullable D.string), D.succeed Nothing ])
        (D.field "items"
            (D.list
                (D.map7 ReviewItem
                    (D.field "variant" D.int)
                    (D.field "page" D.int)
                    (D.field "variant_name" D.string)
                    (D.field "page_name" D.string)
                    (D.oneOf [ D.field "image" (D.nullable imageDecoder), D.succeed Nothing ])
                    (D.oneOf [ D.field "picked" D.bool, D.succeed False ])
                    (D.oneOf [ D.field "note" (D.nullable D.string), D.succeed Nothing ])
                )
            )
        )
        askDecoder


{-| What a grid asks of who sees it (docs/api.md, "Mock grids"): a pick
among its variants, or only a look (a before and an after, the pages of
something built: nothing to choose, notes welcome).
-}
type Ask
    = AsksPick
    | AsksLook


{-| `ask` beside a grid's layout or a review: a look only where it says
so. Left out (an older server) or anything else is a pick, as every grid
was.
-}
askDecoder : Decoder Ask
askDecoder =
    D.oneOf
        [ D.field "ask" D.string
            |> D.map
                (\word ->
                    if word == "look" then
                        AsksLook

                    else
                        AsksPick
                )
        , D.succeed AsksPick
        ]


{-| A message's images as a grid: the variants (columns), the pages
(rows), the image in each cell (by index into the two; a cell may be
missing), and what it asks.
-}
type alias Grid =
    { variants : List String
    , pages : List String
    , cells : List { variant : Int, page : Int, imageId : Int }
    , ask : Ask
    }


gridDecoder : Decoder Grid
gridDecoder =
    D.map4 Grid
        (D.field "variants" (D.list D.string))
        (D.field "pages" (D.list D.string))
        (D.field "cells"
            (D.list
                (D.map3 (\v p i -> { variant = v, page = p, imageId = i })
                    (D.field "variant" D.int)
                    (D.field "page" D.int)
                    (D.field "image_id" D.int)
                )
            )
        )
        askDecoder


{-| An agent's questions: each a short header, the question, 2 to 4
options (the first maybe recommended), one answer or several (`multi`),
and always the person's own words. `state` is open, answered or
withdrawn; `answers` one a question once answered.
-}
type alias Form =
    { id : Int
    , intro : Maybe String
    , questions : List FormQuestion
    , state : String
    , answers : List FormAnswer
    , answeredAt : Maybe Int
    , answeredBy : Maybe String
    }


type alias FormQuestion =
    { header : String
    , question : String
    , multi : Bool
    , options : List { label : String, description : Maybe String, recommended : Bool }
    }


type alias FormAnswer =
    { choices : List String, other : Maybe String, skipped : Bool }


formDecoder : Decoder Form
formDecoder =
    D.map7 Form
        (D.field "id" D.int)
        (D.oneOf [ D.field "intro" (D.nullable D.string), D.succeed Nothing ])
        (D.field "questions"
            (D.list
                (D.map4 FormQuestion
                    (D.field "header" D.string)
                    (D.field "question" D.string)
                    (D.oneOf [ D.field "multi" D.bool, D.succeed False ])
                    (D.field "options"
                        (D.list
                            (D.map3 (\l d r -> { label = l, description = d, recommended = r })
                                (D.field "label" D.string)
                                (D.oneOf [ D.field "description" (D.nullable D.string), D.succeed Nothing ])
                                (D.oneOf [ D.field "recommended" D.bool, D.succeed False ])
                            )
                        )
                    )
                )
            )
        )
        (D.oneOf [ D.field "state" D.string, D.succeed "open" ])
        (D.oneOf
            [ D.field "answers"
                (D.nullable
                    (D.list
                        (D.map3 FormAnswer
                            (D.oneOf [ D.field "choices" (D.list D.string), D.succeed [] ])
                            (D.oneOf [ D.field "other" (D.nullable D.string), D.succeed Nothing ])
                            (D.oneOf [ D.field "skipped" D.bool, D.succeed False ])
                        )
                    )
                )
                |> D.map (Maybe.withDefault [])
            , D.succeed []
            ]
        )
        (D.oneOf [ D.field "answered_at_ms" (D.nullable D.int), D.succeed Nothing ])
        (D.oneOf [ D.at [ "answered_by", "name" ] D.string |> D.map Just, D.succeed Nothing ])


{-| A doc, a view or a saved query a message's words reference
(`#doc:<slug>`, `#view:<slug>`, `#query:<name>`), as the server resolved
it: its kind, its key and its title now. One that is gone is not here
(its words stay words).
-}
type alias Link =
    { kind : String, key : String, title : String }


linkDecoder : Decoder Link
linkDecoder =
    D.map3 Link
        (D.field "kind" D.string)
        (D.field "key" D.string)
        (D.field "title" D.string)


{-| A doc's change recorded against a thread: a quiet line standing just
after message `afterId` (0: before the first), for `changes` changes, the
latest's why. `title` is Nothing when the doc is gone.
-}
type alias DocEvent =
    { id : Int
    , threadId : Int
    , afterId : Int
    , slug : String
    , title : Maybe String
    , change : String
    , why : String
    , by : String
    , changes : Int
    , at : Int
    }


docEventDecoder : Decoder DocEvent
docEventDecoder =
    D.map8 DocEvent
        (D.field "id" D.int)
        (D.field "thread_id" D.int)
        (D.oneOf [ D.field "after_id" D.int, D.succeed 0 ])
        (D.at [ "doc", "slug" ] D.string)
        (D.oneOf [ D.at [ "doc", "title" ] (D.nullable D.string), D.succeed Nothing ])
        (D.field "change" D.string)
        (D.field "why" D.string)
        (D.at [ "by", "name" ] D.string)
        |> D.andThen
            (\e ->
                D.map2 e
                    (D.oneOf [ D.field "changes" D.int, D.succeed 1 ])
                    (D.oneOf [ D.field "updated_ms" D.int, D.field "at_ms" D.int ])
            )


{-| A thread a message's words reference (`#<id>`), as the server
resolved it: its id and its title now.
-}
type alias ThreadRef =
    { id : Int
    , title : String
    }


type alias Tag =
    { id : String
    , name : String
    , written : String
    }


{-| One kind of reaction on a message: how many, and who (oldest first).
-}
type alias Reaction =
    { reaction : String
    , count : Int
    , by : List Named
    }


{-| One of the reactions a person may leave, as the server defines them
(`Workspace.Rules.reactions/0`, the one definition): its key, glyph and
name.
-}
type alias ReactionKind =
    { reaction : String
    , glyph : String
    , label : String
    }


{-| Who someone is, by their id: who wrote, who reacted.
-}
type alias Named =
    { id : String
    , name : String
    }


{-| Someone in the workspace now, as `people` and Team's members say them.
`photo`: their photo's version, if they have one (`Ui.Person`); `zone`: the
name of their time zone, once a browser of theirs has said it.
-}
type alias Someone =
    { id : String
    , name : String
    , photo : Maybe Int
    , zone : Maybe String
    , role : String
    , joinedAt : Int
    , invitedBy : Maybe String
    }


{-| A composer chip: `send` (its words are the message) or `attach` (the
picker, then the composer).
-}
type alias Shortcut =
    { label : String
    , action : String
    }


{-| A page of the list; `more` is the next page's cursor.
-}
type alias Listing =
    { role : String
    , me : String
    , shortcuts : List Shortcut

    -- The records of the page's archived threads, by thread id (an
    -- archived row draws from its record; an open thread's row has none)
    , records : List ( Int, Record )
    , threads : List Thread
    , more : Maybe String
    , people : List Someone
    }


{-| A thread a search found: its list row and its record (none: no
summary kept, or an open thread that never had one), where it matched
(`matchedIn`: of "question", "title", "summary"), and its title, its
summary and its matched questions as parts whose odd places are the
matched words (`Workspace.Found.parts` draws them: never HTML).
-}
type alias FoundThread =
    { thread : Thread
    , record : Maybe Record
    , matchedIn : List String
    , title : List String
    , summary : Maybe (List String)
    , questions : List (List String)
    }


{-| A search's answer: its best threads (twenty at most), whether every
word matched ("all") or any ("any"), and how many threads match in all.
-}
type alias Finding =
    { threads : List FoundThread
    , matched : String
    , count : Int
    }


type alias ThreadPage =
    { role : String
    , me : String
    , thread : Thread
    , shortcuts : List Shortcut
    , messages : List Message
    , more : Bool
    , people : List Someone
    , reactionKinds : List ReactionKind
    , docEvents : List DocEvent
    , searchEvents : List SearchLines.Search
    , record : Maybe Record
    }


statusDecoder : Decoder Status
statusDecoder =
    D.map4 Status
        (D.field "state" D.string)
        (D.field "text" D.string)
        -- `queued` does not expire (null): never, as far as a page lives.
        (D.field "expires_at_ms" (D.oneOf [ D.int, D.null 9007199254740991 ]))
        (D.oneOf [ D.field "agent" (D.nullable threadAgentDecoder), D.succeed Nothing ])


threadDecoder : Decoder Thread
threadDecoder =
    D.map6 Thread
        (D.field "id" D.int)
        (D.field "title" D.string)
        (D.field "last_message_ms" D.int)
        (D.field "last_message_id" D.int)
        (D.oneOf [ D.field "unread" D.int, D.succeed 0 ])
        (D.oneOf [ D.field "status" (D.nullable statusDecoder), D.succeed Nothing ])
        |> D.andThen
            (\t ->
                D.map6 t
                    (D.oneOf [ D.field "needs_you" D.bool, D.succeed False ])
                    (D.oneOf [ D.field "preview" (D.nullable previewDecoder), D.succeed Nothing ])
                    (D.oneOf [ D.field "archived" D.bool, D.succeed False ])
                    (D.oneOf [ D.field "agent" (D.nullable threadAgentDecoder), D.succeed Nothing ])
                    (D.oneOf [ D.field "started_by" (D.nullable D.string), D.succeed Nothing ])
                    (D.oneOf [ D.field "starter_agent" (D.nullable threadAgentDecoder), D.succeed Nothing ])
                    |> D.andThen
                        (\withAgent ->
                            D.map3 withAgent
                                (D.oneOf [ D.field "messages" D.int, D.succeed 0 ])
                                (D.oneOf [ D.field "releases" D.int, D.succeed 0 ])
                                (D.oneOf [ D.field "participants" (D.list namedDecoder), D.succeed [] ])
                                |> D.andThen
                                    (\withPeople ->
                                        D.map withPeople
                                            (D.oneOf [ D.field "pinned" D.bool, D.succeed False ])
                                    )
                        )
            )


threadAgentDecoder : Decoder ThreadAgent
threadAgentDecoder =
    D.map3 ThreadAgent
        (D.field "id" D.int)
        (D.field "name" D.string)
        (D.oneOf [ D.field "online" D.bool, D.succeed False ])


previewDecoder : Decoder Preview
previewDecoder =
    D.map6 Preview
        (D.field "agent" D.bool)
        (D.oneOf [ D.field "author_id" (D.nullable D.string), D.succeed Nothing ])
        (D.field "name" D.string)
        (D.field "text" D.string)
        (D.oneOf [ D.field "images" D.int, D.succeed 0 ])
        (D.oneOf [ D.field "card" (D.nullable D.string), D.succeed Nothing ])


authorDecoder : Decoder Author
authorDecoder =
    D.field "kind" D.string
        |> D.andThen
            (\kind ->
                if kind == "agent" then
                    -- A builder's line names its person (`for`): "bo's agent".
                    D.map3
                        (\id name for ->
                            Agent
                                { id = id
                                , name =
                                    case for of
                                        Just person ->
                                            person ++ "'s agent"

                                        Nothing ->
                                            name
                                }
                        )
                        (D.oneOf [ D.field "agent_id" (D.nullable D.int), D.succeed Nothing ])
                        (D.oneOf [ D.field "name" D.string, D.succeed deployer.name ])
                        (D.oneOf [ D.field "for" (D.nullable (D.field "name" D.string)), D.succeed Nothing ])

                else
                    D.map3 (\id name role -> Person { id = id, name = name, role = role })
                        (D.field "id" D.string)
                        (D.field "name" D.string)
                        (D.oneOf [ D.field "role" (D.nullable D.string), D.succeed Nothing ])
            )


cardDecoder : Decoder Card
cardDecoder =
    D.map8 Card
        (D.field "title" D.string)
        (D.field "ref" D.string)
        (D.field "state" D.string)
        (D.oneOf [ D.field "answered_by" (D.nullable D.string), D.succeed Nothing ])
        (D.oneOf [ D.field "answered_at_ms" (D.nullable D.int), D.succeed Nothing ])
        (D.oneOf [ D.field "withdrawn_at_ms" (D.nullable D.int), D.succeed Nothing ])
        (D.oneOf [ D.field "deploy" D.bool, D.succeed False ])
        (D.oneOf [ D.field "live_in" (D.nullable D.string), D.succeed Nothing ])


archiveByDecoder : Decoder ArchiveBy
archiveByDecoder =
    D.map2 ArchiveBy
        (D.field "name" D.string)
        (D.oneOf [ D.field "role" (D.nullable D.string), D.succeed Nothing ])


archiveCardDecoder : Decoder ArchiveCard
archiveCardDecoder =
    D.map8 ArchiveCard
        (D.field "id" D.int)
        (D.field "state" D.string)
        (D.field "at" D.int)
        (D.oneOf [ D.field "asked_by" (D.nullable (D.map2 Named (D.field "id" D.string) (D.field "name" D.string))), D.succeed Nothing ])
        (D.field "asked_ms" D.int)
        (D.oneOf [ D.field "summary" (D.nullable D.string), D.succeed Nothing ])
        (D.oneOf [ D.field "questions" (D.list D.string), D.succeed [] ])
        (D.oneOf [ D.field "open" (D.list D.string), D.succeed [] ])
        |> D.andThen
            (\card ->
                D.map4 card
                    (D.oneOf [ D.field "releases" (D.list D.string), D.succeed [] ])
                    (D.oneOf [ D.field "answered_by" (D.nullable archiveByDecoder), D.succeed Nothing ])
                    (D.oneOf [ D.field "closed_ms" (D.nullable D.int), D.succeed Nothing ])
                    (D.oneOf [ D.field "thread_archived" D.bool, D.succeed False ])
            )


recordDecoder : Decoder Record
recordDecoder =
    D.map7 Record
        (D.oneOf [ D.field "archived_ms" (D.nullable D.int), D.succeed Nothing ])
        (D.oneOf [ D.field "archived_by" (D.nullable archiveByDecoder), D.succeed Nothing ])
        (D.oneOf [ D.field "summary" (D.nullable D.string), D.succeed Nothing ])
        (D.oneOf [ D.field "questions" (D.list D.string), D.succeed [] ])
        (D.oneOf
            [ D.field "written"
                (D.nullable
                    (D.map3 Written
                        (D.field "by" D.string)
                        (D.oneOf [ D.field "name" D.string, D.succeed "" ])
                        (D.oneOf [ D.field "at_ms" (D.nullable D.int), D.succeed Nothing ])
                    )
                )
            , D.succeed Nothing
            ]
        )
        (D.oneOf [ D.field "releases" (D.list D.string), D.succeed [] ])
        (D.oneOf [ D.field "messages" D.int, D.succeed 0 ])


recordEventDecoder : Decoder RecordEvent
recordEventDecoder =
    D.map2 RecordEvent
        (D.field "thread_id" D.int)
        (D.field "record" (D.nullable recordDecoder))


imageDecoder : Decoder Image
imageDecoder =
    D.map4 Image
        (D.field "id" D.int)
        (D.field "url" D.string)
        (D.field "width" D.int)
        (D.field "height" D.int)


messageDecoder : Decoder Message
messageDecoder =
    D.map8 Message
        (D.field "id" D.int)
        (D.field "thread_id" D.int)
        (D.field "kind" D.string)
        (D.field "author" authorDecoder)
        (D.field "body" D.string)
        (D.oneOf [ D.field "replies" (D.list D.string), D.succeed [] ])
        (D.oneOf [ D.field "card" (D.nullable cardDecoder), D.succeed Nothing ])
        (D.oneOf [ D.field "images" (D.list imageDecoder), D.succeed [] ])
        |> D.andThen
            (\m ->
                D.map5 m
                    (D.field "at_ms" D.int)
                    (D.oneOf [ D.field "client_ref" (D.nullable D.string), D.succeed Nothing ])
                    (D.oneOf [ D.field "aside" D.bool, D.succeed False ])
                    (D.oneOf [ D.field "tags" (D.list tagDecoder), D.succeed [] ])
                    (D.oneOf [ D.field "reactions" (D.list reactionDecoder), D.succeed [] ])
                    |> D.andThen
                        (\withReactions ->
                            D.map6 withReactions
                                (D.oneOf [ D.field "refs" (D.list threadRefDecoder), D.succeed [] ])
                                (D.oneOf [ D.field "handover_ref" (D.nullable D.string), D.succeed Nothing ])
                                (D.oneOf [ D.field "links" (D.list linkDecoder), D.succeed [] ])
                                (D.oneOf [ D.field "form" (D.nullable formDecoder), D.succeed Nothing ])
                                (D.oneOf [ D.field "answers_to" (D.nullable D.int), D.succeed Nothing ])
                                (D.oneOf [ D.field "grid" (D.nullable gridDecoder), D.succeed Nothing ])
                                |> D.andThen
                                    (\withGrid ->
                                        -- A review an older server never sends, or one this
                                        -- client cannot read: the message's words stand.
                                        -- The archive card likewise: one this client cannot
                                        -- read leaves the message's words.
                                        D.map3 withGrid
                                            (D.oneOf [ D.field "review" (D.nullable reviewDecoder), D.succeed Nothing ])
                                            (D.oneOf [ D.field "archive" (D.nullable archiveCardDecoder), D.succeed Nothing ])
                                            (D.oneOf [ D.field "archive_tap" (D.nullable D.int), D.succeed Nothing ])
                                    )
                        )
            )


{-| A field a newer server adds: its default only when it is absent (a
present field of the wrong shape still fails).
-}
optionalField : String -> Decoder a -> a -> Decoder a
optionalField name decoder default =
    D.maybe (D.field name D.value)
        |> D.andThen
            (\present ->
                case present of
                    Just _ ->
                        D.field name decoder

                    Nothing ->
                        D.succeed default
            )


threadRefDecoder : Decoder ThreadRef
threadRefDecoder =
    D.map2 ThreadRef (D.field "id" D.int) (D.field "title" D.string)


tagDecoder : Decoder Tag
tagDecoder =
    D.map3 Tag (D.field "id" D.string) (D.field "name" D.string) (D.field "written" D.string)


namedDecoder : Decoder Named
namedDecoder =
    D.map2 Named (D.field "id" D.string) (D.field "name" D.string)


reactionDecoder : Decoder Reaction
reactionDecoder =
    D.map3 Reaction
        (D.field "reaction" D.string)
        (D.field "count" D.int)
        (D.oneOf [ D.field "by" (D.list namedDecoder), D.succeed [] ])


reactionKindDecoder : Decoder ReactionKind
reactionKindDecoder =
    D.map3 ReactionKind (D.field "reaction" D.string) (D.field "glyph" D.string) (D.field "label" D.string)


peopleDecoder : Decoder (List Someone)
peopleDecoder =
    D.oneOf [ D.field "people" (D.list someoneDecoder), D.succeed [] ]


someoneDecoder : Decoder Someone
someoneDecoder =
    D.map7 Someone
        (D.field "id" D.string)
        (D.field "name" D.string)
        (D.oneOf [ D.field "photo" (D.nullable D.int), D.succeed Nothing ])
        (D.oneOf [ D.field "zone" (D.nullable D.string), D.succeed Nothing ])
        (D.oneOf [ D.field "role" D.string, D.succeed "member" ])
        (D.oneOf [ D.field "joined_at_ms" D.int, D.succeed 0 ])
        (D.oneOf [ D.field "invited_by" (D.nullable (D.field "name" D.string)), D.succeed Nothing ])


shortcutDecoder : Decoder Shortcut
shortcutDecoder =
    D.map2 Shortcut (D.field "label" D.string) (D.field "action" D.string)


shortcutsDecoder : Decoder (List Shortcut)
shortcutsDecoder =
    D.oneOf [ D.field "shortcuts" (D.list shortcutDecoder), D.succeed [] ]


{-| The list's first page, or the page after a cursor (`Listing.more`).
-}
fetchThreads : Config -> Maybe String -> (Result Api.Error Listing -> msg) -> Cmd msg
fetchThreads config before toMsg =
    fetchList config
        (case before of
            Just cursor ->
                "?before=" ++ cursor

            Nothing ->
                ""
        )
        toMsg


{-| "All threads": the open threads and the archived ones together, one
list newest activity first (an owner's pins still first), its first page
or the page after a cursor.
-}
fetchAll : Config -> Maybe String -> (Result Api.Error Listing -> msg) -> Cmd msg
fetchAll config before toMsg =
    fetchList config
        ("?archived=all"
            ++ (case before of
                    Just cursor ->
                        "&before=" ++ cursor

                    Nothing ->
                        ""
               )
        )
        toMsg


{-| The archived threads alone, newest activity first: the first page or
the page after a cursor.
-}
fetchArchived : Config -> Maybe String -> (Result Api.Error Listing -> msg) -> Cmd msg
fetchArchived config before toMsg =
    fetchList config
        ("?archived=1"
            ++ (case before of
                    Just cursor ->
                        "&before=" ++ cursor

                    Nothing ->
                        ""
               )
        )
        toMsg


{-| The threads a search finds, open and archived together, the last
word as a prefix while it is being typed (the server's rule: none after
a space).
-}
findThreads : Config -> String -> (Result Api.Error Finding -> msg) -> Cmd msg
findThreads config words toMsg =
    Api.get config (config.apiBase ++ "/threads?archived=all&prefix=1&q=" ++ Url.percentEncode words) findingDecoder toMsg


findingDecoder : Decoder Finding
findingDecoder =
    D.map3 Finding
        (D.field "threads"
            (D.list
                (D.map6 FoundThread
                    threadDecoder
                    (D.oneOf [ D.field "record" (D.nullable recordDecoder), D.succeed Nothing ])
                    (D.oneOf [ D.field "matched_in" (D.list D.string), D.succeed [] ])
                    (D.oneOf [ D.field "title_parts" (D.list D.string), D.map List.singleton (D.field "title" D.string) ])
                    (D.oneOf [ D.field "summary_parts" (D.nullable (D.list D.string)), D.succeed Nothing ])
                    (D.oneOf [ D.field "matched_questions" (D.list (D.field "parts" (D.list D.string))), D.succeed [] ])
                )
            )
        )
        (D.oneOf [ D.field "matched" D.string, D.succeed "all" ])
        (D.oneOf [ D.field "count" D.int, D.succeed 0 ])


fetchList : Config -> String -> (Result Api.Error Listing -> msg) -> Cmd msg
fetchList config query toMsg =
    Api.get config (config.apiBase ++ query) listingDecoder toMsg


{-| A page of the list.
-}
listingDecoder : Decoder Listing
listingDecoder =
    D.map7 Listing
        (D.field "role" D.string)
        (D.field "me" D.string)
        shortcutsDecoder
        (D.field "threads"
            (D.list
                (D.oneOf
                    [ D.map2 (\id record -> [ ( id, record ) ]) (D.field "id" D.int) (D.field "record" recordDecoder)
                    , D.succeed []
                    ]
                )
                |> D.map List.concat
            )
        )
        (D.field "threads" (D.list threadDecoder))
        (D.oneOf [ D.field "more" (D.nullable D.string), D.succeed Nothing ])
        peopleDecoder


{-| A thread's newest page, or the page before message `before`.
-}
fetchThread : Config -> Int -> Maybe Int -> (Result Api.Error ThreadPage -> msg) -> Cmd msg
fetchThread config id before toMsg =
    Api.get config
        (config.apiBase
            ++ "/threads/"
            ++ String.fromInt id
            ++ (case before of
                    Just b ->
                        "?before=" ++ String.fromInt b

                    Nothing ->
                        ""
               )
        )
        (D.map6 ThreadPage
            (D.field "role" D.string)
            (D.field "me" D.string)
            -- The reader's own pin rides beside the thread, not in it.
            (D.map2 (\t p -> { t | pinned = p })
                (D.field "thread" threadDecoder)
                (D.oneOf [ D.field "pinned" D.bool, D.succeed False ])
            )
            shortcutsDecoder
            (D.field "messages" (D.list messageDecoder))
            (D.oneOf [ D.field "more" D.bool, D.succeed False ])
            |> D.andThen
                (\page ->
                    D.map5 page
                        peopleDecoder
                        (D.oneOf [ D.field "reactions" (D.list reactionKindDecoder), D.succeed [] ])
                        (D.oneOf [ D.field "doc_events" (D.list docEventDecoder), D.succeed [] ])
                        -- A server from before the agents' searches sends none.
                        (D.oneOf [ D.field "search_events" (D.list SearchLines.decoder), D.succeed [] ])
                        -- A server from before the record sends none.
                        (D.oneOf [ D.field "record" (D.nullable recordDecoder), D.succeed Nothing ])
                )
        )
        toMsg


{-| Send a message: to a thread, or (no thread) as a new thread's first.
`ref` is the optimistic row's id, echoed back on the real one.
-}
post : Config -> Maybe Int -> { text : String, ref : String, files : List File } -> (Result Api.Error { message : Message, thread : Thread } -> msg) -> Cmd msg
post config thread { text, ref, files } toMsg =
    let
        url =
            case thread of
                Just id ->
                    config.apiBase ++ "/threads/" ++ String.fromInt id ++ "/messages"

                Nothing ->
                    config.apiBase ++ "/threads"

        decoder =
            D.map2 (\m t -> { message = m, thread = t })
                (D.field "message" messageDecoder)
                (D.field "thread" threadDecoder)
    in
    case postEncoding files of
        AsJson ->
            Api.post config url (postJson { text = text, ref = ref }) decoder toMsg

        AsMultipart ->
            Api.sendParts config
                url
                (Http.stringPart "text" text
                    :: Http.stringPart "client_ref" ref
                    :: List.map (Http.filePart "images[]") files
                )
                decoder
                toMsg


{-| How a post travels. Words alone go as JSON: no upload slot and no
upload minute (the server spends those on multipart only), so two quick
messages never meet "One upload at a time". Multipart only with images.
-}
type PostEncoding
    = AsJson
    | AsMultipart


postEncoding : List File -> PostEncoding
postEncoding files =
    if List.isEmpty files then
        AsJson

    else
        AsMultipart


{-| A words-only post's JSON body.
-}
postJson : { text : String, ref : String } -> E.Value
postJson { text, ref } =
    E.object [ ( "text", E.string text ), ( "client_ref", E.string ref ) ]


markRead : Config -> Int -> Int -> (Result Api.Error () -> msg) -> Cmd msg
markRead config thread messageId toMsg =
    Api.post config
        (config.apiBase ++ "/threads/" ++ String.fromInt thread ++ "/read")
        (E.object [ ( "message_id", E.int messageId ) ])
        (D.succeed ())
        toMsg


rename : Config -> Int -> String -> (Result Api.Error Thread -> msg) -> Cmd msg
rename config thread title toMsg =
    Api.post config
        (config.apiBase ++ "/threads/" ++ String.fromInt thread ++ "/title")
        (E.object [ ( "title", E.string title ) ])
        (D.field "thread" threadDecoder)
        toMsg


{-| The reader's own pin on a thread, on or off.
-}
pin : Config -> Int -> Bool -> (Result Api.Error () -> msg) -> Cmd msg
pin config thread on toMsg =
    Api.post config
        (config.apiBase
            ++ "/threads/"
            ++ String.fromInt thread
            ++ (if on then
                    "/pin"

                else
                    "/unpin"
               )
        )
        (E.object [])
        (D.succeed ())
        toMsg


archive : Config -> Int -> (Result Api.Error () -> msg) -> Cmd msg
archive config thread toMsg =
    Api.post config
        (config.apiBase ++ "/threads/" ++ String.fromInt thread ++ "/archive")
        (E.object [])
        (D.succeed ())
        toMsg


{-| "Archive?": the reader's message with the thread's archive card on
it, checking (409 `archive_open`: the thread has a live card already;
409 `archived`: it is archived).
-}
archiveAsk : Config -> Int -> (Result Api.Error Message -> msg) -> Cmd msg
archiveAsk config thread toMsg =
    Api.post config
        (config.apiBase ++ "/threads/" ++ String.fromInt thread ++ "/archive-card")
        (E.object [])
        (D.field "message" messageDecoder)
        toMsg


{-| A tap on the thread's archive card: `archive` (True) or keep it open.
`at` is the message the card stood on as it was drawn (409 `changed`
when the agent changed it since). The card's message and the tap's own.
-}
archiveTap : Config -> Int -> { card : Int, at : Int, archive : Bool } -> (Result Api.Error { message : Maybe Message, answer : Message } -> msg) -> Cmd msg
archiveTap config thread tap toMsg =
    Api.post config
        (config.apiBase ++ "/threads/" ++ String.fromInt thread ++ "/archive-cards/" ++ String.fromInt tap.card ++ "/answer")
        (E.object
            [ ( "answer"
              , E.string
                    (if tap.archive then
                        "archive"

                     else
                        "keep"
                    )
              )
            , ( "at", E.int tap.at )
            ]
        )
        (D.map2 (\m a -> { message = m, answer = a })
            (D.field "message" (D.nullable messageDecoder))
            (D.field "answer" messageDecoder)
        )
        toMsg


{-| An archived thread's summary and questions, rewritten (its maker or
an owner; anyone else is told 404), from the record written at `at`.
-}
saveRecord : Config -> Int -> { summary : String, questions : List String, at : Maybe Int } -> (Result Api.Error Record -> msg) -> Cmd msg
saveRecord config thread edit toMsg =
    Api.post config
        (config.apiBase ++ "/threads/" ++ String.fromInt thread ++ "/record")
        (E.object
            [ ( "summary", E.string edit.summary )
            , ( "questions", E.list E.string edit.questions )

            -- When the record this was made from was written: one written
            -- since is refused (409 `record_changed`).
            , ( "at", edit.at |> Maybe.map E.int |> Maybe.withDefault E.null )
            ]
        )
        (D.field "record" recordDecoder)
        toMsg


{-| Back into everyone's list (the thread's maker or an owner; anyone
else is told 404).
-}
unarchive : Config -> Int -> (Result Api.Error Thread -> msg) -> Cmd msg
unarchive config thread toMsg =
    Api.post config
        (config.apiBase ++ "/threads/" ++ String.fromInt thread ++ "/unarchive")
        (E.object [])
        (D.field "thread" threadDecoder)
        toMsg


{-| Move a thread between its starter's own agent (`mine`) and the main
agent (`main`): its starter or an owner (the server decides). The move's
line and the thread as it is now.
-}
moveThread : Config -> Int -> String -> (Result Api.Error { message : Message, thread : Thread } -> msg) -> Cmd msg
moveThread config thread to toMsg =
    Api.post config
        (config.apiBase ++ "/threads/" ++ String.fromInt thread ++ "/agent")
        (E.object [ ( "to", E.string to ) ])
        (D.map2 (\m t -> { message = m, thread = t })
            (D.field "message" messageDecoder)
            (D.field "thread" threadDecoder)
        )
        toMsg


{-| An owner's answer to a card: `True` approves (Ship it). Any owner
may answer; the first answer stands (409 after).
-}
answer : Config -> Int -> Bool -> (Result Api.Error Message -> msg) -> Cmd msg
answer config messageId approve toMsg =
    Api.post config
        (config.apiBase ++ "/messages/" ++ String.fromInt messageId ++ "/answer")
        (E.object
            [ ( "answer"
              , E.string
                    (if approve then
                        "approve"

                     else
                        "decline"
                    )
              )
            ]
        )
        (D.field "card" messageDecoder)
        toMsg


{-| A message's reactions now (`{message_id, reactions}`): the answer to
a reaction, and the thread channel's `reactions` event.
-}
type alias Reactions =
    { messageId : Int
    , reactions : List Reaction
    }


reactionsDecoder : Decoder Reactions
reactionsDecoder =
    D.map2 Reactions
        (D.field "message_id" D.int)
        (D.field "reactions" (D.list reactionDecoder))


{-| The reader's reaction of a kind on a message, on, or off when it is
there already (one of each kind per person per message).
-}
react : Config -> Int -> String -> (Result Api.Error Reactions -> msg) -> Cmd msg
react config messageId reaction toMsg =
    Api.post config
        (config.apiBase ++ "/messages/" ++ String.fromInt messageId ++ "/react")
        (E.object [ ( "reaction", E.string reaction ) ])
        reactionsDecoder
        toMsg


{-| Someone in the open thread is typing (`typing: true`) or stopped: the
thread channel's `typing`, the name the server's.
-}
type alias Typing =
    { userId : String
    , name : String
    , typing : Bool
    }


typingDecoder : Decoder Typing
typingDecoder =
    D.map3 Typing
        (D.field "user_id" D.string)
        (D.field "name" D.string)
        (D.oneOf [ D.field "typing" D.bool, D.succeed True ])


{-| The lobby's line: `{thread_id, kind, message_id?, title?, author_id?, at_ms?, preview?, status?}`.
-}
type alias Activity =
    { threadId : Int
    , kind : String
    , messageId : Maybe Int
    , title : Maybe String
    , authorId : Maybe String
    , at : Maybe Int
    , preview : Maybe Preview
    }


activityDecoder : Decoder Activity
activityDecoder =
    D.map6 Activity
        (D.field "thread_id" D.int)
        (D.oneOf [ D.field "kind" D.string, D.succeed "" ])
        (D.maybe (D.field "message_id" D.int))
        (D.maybe (D.field "title" D.string))
        (D.oneOf [ D.field "author_id" (D.nullable D.string), D.succeed Nothing ])
        (D.maybe (D.field "at_ms" D.int))
        |> D.andThen
            (\a ->
                D.map a (D.oneOf [ D.field "preview" (D.nullable previewDecoder), D.succeed Nothing ])
            )


statusEventDecoder : Decoder { threadId : Int, status : Maybe Status }
statusEventDecoder =
    D.map2 (\t s -> { threadId = t, status = s })
        (D.field "thread_id" D.int)
        (D.field "status" (D.nullable statusDecoder))
