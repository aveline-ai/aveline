module DocPinsTest exposing (suite)

{-| The reader's own pinned docs and views (docs/client.md, "Pins"): the
rule (`Workspace.Pins`), each row what happens in order and what is pinned
after it; then the rail, the views menu and the heads that draw it.
-}

import Expect
import Html
import Html.Attributes
import Json.Decode as D
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector exposing (Selector, attribute, class, id, text)
import Workspace.Config as Config
import Workspace.DocsMenus as Menus
import Workspace.DocsPane as Docs exposing (Msg(..), Thing(..))
import Workspace.Http as Api
import Workspace.Pins as Pins exposing (Pins)
import Workspace.Route exposing (DocsAt(..))
import Workspace.TagFilter exposing (Key(..))
import Workspace.Views as V


suite : Test
suite =
    describe "Pinned docs and views"
        [ rule
        , leading
        , rail
        , menu
        , heads
        , refusals
        ]



-- THE RULE


type Event
    = Came (List String)
      -- A read of them all, or of one, sent when so many changes were known.
    | Late Int (List String)
    | LateOne Int String Bool
    | Heard String Bool
    | Pressed String Bool
    | Answered String
    | Refused String


type alias Row =
    { slug : String }


rule : Test
rule =
    describe "what is pinned" <|
        List.map
            (\( name, events, expected ) ->
                test name <|
                    \_ -> List.foldl happens ( Pins.start, [] ) events |> Tuple.mapBoth slugs List.reverse |> Expect.equal expected
            )
            [ ( "as the server says, in its order", [ Came [ "b", "a" ] ], ( [ "b", "a" ], [] ) )
            , ( "a press is there at once, last, and asked", [ Came [ "a" ], Pressed "c" True ], ( [ "a", "c" ], [ "c on" ] ) )
            , ( "answered: so it is", [ Came [ "a" ], Pressed "c" True, Answered "c" ], ( [ "a", "c" ], [ "c on" ] ) )
            , ( "refused: as it was", [ Came [ "a" ], Pressed "c" True, Refused "c" ], ( [ "a" ], [ "c on" ] ) )
            , ( "unpinned, at once", [ Came [ "a", "b", "c" ], Pressed "b" False ], ( [ "a", "c" ], [ "b off" ] ) )
            , ( "an unpin refused is back in its own place", [ Came [ "a", "b", "c" ], Pressed "b" False, Refused "b" ], ( [ "a", "b", "c" ], [ "b off" ] ) )
            , ( "pressed again before the answer: asked once, then for the last press", [ Came [], Pressed "a" True, Pressed "a" False, Answered "a" ], ( [], [ "a on", "a off" ] ) )
            , ( "there and back before the answer: nothing more to ask", [ Came [], Pressed "a" True, Pressed "a" False, Pressed "a" True, Answered "a" ], ( [ "a" ], [ "a on" ] ) )
            , ( "pressed again, and the first refused", [ Came [], Pressed "a" True, Pressed "a" False, Refused "a" ], ( [], [ "a on" ] ) )
            , ( "the list asked before the press and come after it: the press holds", [ Pressed "a" True, Late 0 [ "b" ] ], ( [ "b", "a" ], [ "a on" ] ) )
            , ( "another tab's", [ Came [ "a" ], Heard "b" True, Heard "a" False ], ( [ "b" ], [] ) )
            , ( "one's own, heard before its answer", [ Came [ "a" ], Pressed "b" True, Heard "b" True, Answered "b" ], ( [ "a", "b" ], [ "b on" ] ) )
            , ( "heard again: in its place", [ Came [ "a", "b" ], Heard "a" True ], ( [ "a", "b" ], [] ) )
            , ( "two things at once are two asks", [ Came [], Pressed "a" True, Pressed "b" True, Refused "a", Answered "b" ], ( [ "b" ], [ "a on", "b on" ] ) )
            , ( "a list from before the press, come after its answer: the press stays", [ Came [ "b" ], Pressed "a" True, Answered "a", Late 0 [ "b" ] ], ( [ "b", "a" ], [ "a on" ] ) )
            , ( "and what else it says is taken", [ Came [ "b" ], Pressed "a" True, Answered "a", Late 0 [ "c", "b" ] ], ( [ "c", "b", "a" ], [ "a on" ] ) )
            , ( "an unpin, and a list from before it", [ Came [ "a", "b" ], Pressed "a" False, Answered "a", Late 0 [ "a", "b" ] ], ( [ "b" ], [ "a off" ] ) )
            , ( "a doc read before the press, come after its answer", [ Came [], Pressed "a" True, Answered "a", LateOne 0 "a" False ], ( [ "a" ], [ "a on" ] ) )
            , ( "a doc read before another tab's word", [ Came [ "a" ], Heard "a" False, LateOne 0 "a" True ], ( [], [] ) )
            , ( "a doc read after it is the newer", [ Came [ "a" ], Heard "a" False, LateOne 1 "a" True ], ( [ "a" ], [] ) )
            , ( "two lists, the older one last", [ Heard "a" True, Late 1 [ "a", "b" ], Late 0 [] ], ( [ "a", "b" ], [] ) )
            , ( "another tab's word after the ask beats the answer: theirs was the later", [ Came [], Pressed "a" True, Heard "a" True, Heard "a" False, Answered "a" ], ( [], [ "a on" ] ) )
            , ( "or the earlier, and one's own word follows", [ Came [], Pressed "a" True, Heard "a" False, Answered "a", Heard "a" True ], ( [ "a" ], [ "a on" ] ) )
            , ( "an answer to nothing asked", [ Came [ "a" ], Answered "b" ], ( [ "a" ], [] ) )
            ]


happens : Event -> ( Pins Row, List String ) -> ( Pins Row, List String )
happens event ( pins, asked ) =
    let
        rows =
            List.map (\s -> ( s, Just { slug = s } ))

        ask slug want ( next, yes ) =
            if yes then
                ( next, word slug want :: asked )

            else
                ( next, asked )

        word slug want =
            slug
                ++ (if want then
                        " on"

                    else
                        " off"
                   )
    in
    case event of
        Came all ->
            ( Pins.came { at = Pins.now pins, found = rows all } pins, asked )

        Late at all ->
            ( Pins.came { at = at, found = rows all } pins, asked )

        LateOne at slug on ->
            ( Pins.learn slug { at = at, found = on } (Just { slug = slug }) pins, asked )

        Heard slug on ->
            ( Pins.hear slug on (Just { slug = slug }) pins, asked )

        Pressed slug on ->
            Pins.press slug on (Just { slug = slug }) pins |> ask slug on

        Answered slug ->
            case Pins.answered slug (Just { slug = slug }) pins of
                ( next, Just want ) ->
                    ( next, word slug want :: asked )

                ( next, Nothing ) ->
                    ( next, asked )

        Refused slug ->
            ( Pins.refused slug pins, asked )


slugs : Pins Row -> List String
slugs pins =
    Pins.lead pins [] |> List.map .slug


leading : Test
leading =
    let
        rows names =
            List.map Row names

        pins =
            Pins.came { at = 0, found = [ ( "c", Just { slug = "c" } ), ( "z", Just { slug = "z" } ), ( "y", Nothing ) ] } Pins.start
    in
    describe "a list led by them"
        [ test "first, in the order pinned, one the list has not come to among them; the others as they were; none twice" <|
            \_ -> Pins.lead pins (rows [ "a", "b", "c", "d" ]) |> List.map .slug |> Expect.equal [ "c", "z", "a", "b", "d" ]
        , test "the next page brings one that leads already: still once" <|
            \_ -> Pins.lead pins (rows [ "a", "b", "c", "d", "z", "e" ]) |> List.map .slug |> Expect.equal [ "c", "z", "a", "b", "d", "e" ]
        , test "pinned with its row not known yet: in its place when the list has it" <|
            \_ -> Pins.lead pins (rows [ "x", "y" ]) |> List.map .slug |> Expect.equal [ "c", "z", "y", "x" ]
        , test "none pinned: the list itself" <|
            \_ -> Pins.lead Pins.start (rows [ "b", "a" ]) |> List.map .slug |> Expect.equal [ "b", "a" ]
        , test "the list's own rows alone, the pinned first" <|
            \_ -> Pins.order pins (rows [ "a", "b", "c", "d" ]) |> List.map .slug |> Expect.equal [ "c", "a", "b", "d" ]
        ]



-- THE PANE


step : Msg -> Docs.Model -> Docs.Model
step msg model =
    let
        ( next, _, _ ) =
            Docs.update context msg model
    in
    next


context : Docs.Context
context =
    { config = Config.defaults, now = 1795000000000, focus = \_ -> Cmd.none, guard = \_ -> Cmd.none, stash = \_ -> Cmd.none, unstash = \_ -> Cmd.none, keep = Cmd.none, seen = True, faces = \p -> { id = p.id, name = p.name, src = Nothing, online = False } }


item : String -> Docs.Item
item slug =
    { slug = slug, title = "The " ++ slug, tags = [], version = 1, orientation = slug == "orientation", by = { kind = "user", id = Nothing, name = "Ann", role = Nothing, for = Nothing }, atMs = 0 }


answer : Maybe (List String) -> List String -> Docs.Model -> Docs.Model
answer pins docs model =
    step (GotList model.asked False (Ok { docs = List.map item docs, more = Just "1_1", pins = Maybe.map (\all -> { at = 0, found = List.map item all }) pins, tally = Nothing, view = Nothing })) model


view : String -> V.View
view slug =
    { slug = slug, name = "View " ++ slug, tags = [], editedDays = Nothing, groupBy = Nothing, sort = "recent", layout = "list", count = Just 6 }


{-| All docs: the orientation, then a to d; d and z (a page away) pinned.
Four views, the third pinned.
-}
start : DocsAt -> Docs.Model
start at =
    Docs.init context at
        |> Tuple.first
        |> step (ViewsMsg (V.GotViews (Ok { views = List.map view [ "v1", "v2", "v3", "v4" ], total = Just 30, pins = { at = 0, found = [ "v3" ] } })))
        |> answer (Just [ "d", "z" ]) [ "orientation", "a", "b", "c", "d" ]


column : Docs.Model -> Query.Single Msg
column model =
    Html.div [] (Docs.columnView context model) |> Query.fromHtml


detail : Docs.Model -> Query.Single Msg
detail model =
    Html.div [] (Docs.detailView context model) |> Query.fromHtml


{-| The rows drawn, in order.
-}
rowsAre : List String -> Docs.Model -> Expect.Expectation
rowsAre expected model =
    Expect.all
        ((\all -> all |> Query.count (Expect.equal (List.length expected)))
            :: List.indexedMap (\i slug all -> all |> Query.index i |> Query.has [ id ("av-doc-row-" ++ slug) ]) expected
        )
        (column model |> Query.findAll [ class "av-doc-item" ])


aria : String -> String -> Selector
aria name value =
    attribute (Html.Attributes.attribute ("aria-" ++ name) value)


pinIs : Bool -> String -> Query.Single Msg -> Expect.Expectation
pinIs on name page =
    page
        |> Query.find [ id name ]
        |> Query.has
            (if on then
                [ class "is-on", aria "pressed" "true", class "av-ico-pin-solid" ]

             else
                [ aria "pressed" "false", class "av-ico-pin" ]
            )


pressed : Bool -> String -> Docs.Model -> Docs.Model
pressed on slug =
    step (Pin ADoc slug on ("av-doc-pin-" ++ slug))


rail : Test
rail =
    describe "the rail"
        [ test "All docs: the pinned lead, then the orientation and the rest; each once, each with its pin" <|
            \_ ->
                Expect.all
                    [ rowsAre [ "d", "z", "orientation", "a", "b", "c" ]
                    , column >> pinIs True "av-doc-pin-d"
                    , column >> pinIs False "av-doc-pin-a"
                    , column >> Query.find [ id "av-doc-pin-a" ] >> Query.has [ aria "label" "Pin The a" ]
                    , column >> Query.find [ id "av-doc-pin-a" ] >> Event.simulate Event.click >> Event.expect (Pin ADoc "a" True "av-doc-pin-a")
                    , column >> Query.find [ id "av-doc-row-a" ] >> Query.hasNot [ class "av-pin" ]
                    ]
                    (start DocList)
        , test "the next page: one of its docs leads already, and is not there twice" <|
            \_ ->
                start DocList
                    |> step More
                    |> (\m -> step (GotList m.asked True (Ok { docs = [ item "y", item "z" ], more = Nothing, pins = Nothing, tally = Nothing, view = Nothing })) m)
                    |> rowsAre [ "d", "z", "orientation", "a", "b", "c", "y" ]
        , test "a press moves the row at once; refused, it is back" <|
            \_ ->
                Expect.all
                    [ pressed True "b" >> rowsAre [ "d", "z", "b", "orientation", "a", "c" ]
                    , pressed False "d" >> rowsAre [ "z", "orientation", "a", "b", "c", "d" ]
                    , pressed False "z" >> rowsAre [ "d", "orientation", "a", "b", "c" ]
                    , pressed True "b" >> step (PinSaid ADoc "b" True (Err Api.NetworkError)) >> rowsAre [ "d", "z", "orientation", "a", "b", "c" ]
                    , pressed False "d" >> step (PinSaid ADoc "d" False (Err Api.NetworkError)) >> rowsAre [ "d", "z", "orientation", "a", "b", "c" ]
                    ]
                    (start DocList)
        , test "with a filter or a view on, the order is the list's own; a pinned row still shows its pin" <|
            \_ ->
                let
                    narrowed change =
                        start DocList |> step change |> answer (Just [ "d", "z" ]) [ "b", "d" ] |> Expect.all [ rowsAre [ "b", "d" ], column >> pinIs True "av-doc-pin-d" ]
                in
                Expect.all
                    [ \_ -> narrowed (Filter "area:api")
                    , \_ -> start (DocView "v1" Nothing) |> Expect.all [ rowsAre [ "orientation", "a", "b", "c", "d" ], column >> pinIs True "av-doc-pin-d" ]
                    ]
                    ()
        , test "another tab's press: the row it was told, or the one here" <|
            \_ ->
                let
                    heard slug on doc =
                        Docs.pinHeard context { thing = ADoc, slug = slug, pinned = on, doc = doc } >> Tuple.first
                in
                Expect.all
                    [ heard "q" True (Just (item "q")) >> rowsAre [ "d", "z", "q", "orientation", "a", "b", "c" ]
                    , heard "d" False Nothing >> rowsAre [ "z", "orientation", "a", "b", "c", "d" ]
                    ]
                    (start DocList)
        , test "a list, a doc or the views asked before a press and come after its answer undo nothing" <|
            \_ ->
                let
                    ok thing slug =
                        step (PinSaid thing slug True (Ok { thing = thing, slug = slug, pinned = True, doc = Nothing }))
                in
                Expect.all
                    [ pressed True "b" >> ok ADoc "b" >> answer (Just [ "d", "z" ]) [ "orientation", "a", "b", "c", "d" ] >> rowsAre [ "d", "z", "b", "orientation", "a", "c" ]
                    , Docs.show context (DocHistory "b")
                        >> Tuple.first
                        >> pressed True "b"
                        >> ok ADoc "b"
                        >> step (GotHistory "b" (Ok { slug = "b", title = "The b", latest = 2, versions = [], more = Nothing, deleted = False, pinned = Just { at = 0, found = False } }))
                        >> detail
                        >> pinIs True "av-doc-pin"
                    , step (Pin AView "v1" True "av-view-pin")
                        >> ok AView "v1"
                        >> step (ViewsMsg (V.GotViews (Ok { views = List.map view [ "v1", "v2", "v3", "v4" ], total = Just 30, pins = { at = 0, found = [ "v3" ] } })))
                        >> (\m -> Menus.choices m.views m.viewPins m.viewSlug |> List.filterMap .pin |> List.filter Tuple.second |> List.map Tuple.first)
                        >> Expect.equal [ "v3", "v1" ]
                    ]
                    (start DocList)
        , test "a server from before pins: no pin is on, and the list is the list" <|
            \_ ->
                Docs.init context DocList |> Tuple.first |> answer Nothing [ "a", "b" ] |> Expect.all [ rowsAre [ "a", "b" ], column >> pinIs False "av-doc-pin-a" ]
        ]


menu : Test
menu =
    let
        open =
            start DocList |> step OpenViews

        labels m =
            Menus.choices m.views m.viewPins m.viewSlug |> List.filter (not << .act) |> List.map .label

        keys =
            \all m -> List.foldl (\k -> step (MenuKey k)) m all

        at i pin =
            .menu >> Expect.equal (Menus.ViewsOpen { at = i, pin = pin })
    in
    describe "the views menu"
        [ test "an arrow on the button opens the menu, and one pressed before the focus is in it moves as it would there" <|
            \_ ->
                Expect.all
                    [ step (ButtonKey Down) >> at 0 False
                    , step OpenViews >> step (ButtonKey Down) >> at 1 False
                    , step OpenViews >> step (ButtonKey Down) >> step (MenuKey Down) >> step (MenuKey Down) >> step (MenuKey Right) >> at 3 True
                    , step OpenViews >> step (ButtonKey End) >> .menu >> Expect.notEqual (Menus.ViewsOpen { at = 0, pin = False })
                    , step OpenViews >> step (ButtonKey Away) >> .menu >> Expect.equal Menus.Closed
                    , step (ButtonKey Away) >> .menu >> Expect.equal Menus.Closed
                    , step (ButtonKey (Letter "t")) >> .menu >> Expect.equal Menus.Closed
                    , \_ -> List.map Menus.opens [ Down, Up, Home, End, Away, Press, Letter "d" ] |> Expect.equal [ True, True, False, False, False, False, False ]
                    ]
                    (start DocList)
        , test "All docs, then the pinned, then the others; each saved view has its pin, All docs none" <|
            \_ ->
                Expect.all
                    [ labels >> Expect.equal [ "All docs", "View v3", "View v1", "View v2", "View v4" ]
                    , column >> Query.find [ id "av-views-pin-v3" ] >> Query.has [ aria "checked" "true", aria "label" "Unpin View v3", class "av-ico-pin-solid" ]
                    , column >> Query.find [ id "av-views-pin-v1" ] >> Query.has [ aria "checked" "false", attribute (Html.Attributes.attribute "role" "menuitemcheckbox") ]
                    , column >> Query.findAll [ class "av-menu-pinned" ] >> Query.count (Expect.equal 4)
                    , column >> Query.find [ id "av-views-pin-v1" ] >> Event.simulate Event.click >> Event.expect (Pin AView "v1" True "av-views-pin-v1")
                    ]
                    open
        , test "the keys: Right to a row's pin, down the pins, Left to the name; All docs and New view have none" <|
            \_ ->
                Expect.all
                    [ \_ -> open |> keys [ Right ] |> at 0 False
                    , \_ -> open |> keys [ Down, Right ] |> at 1 True
                    , \_ -> open |> keys [ Down, Right, Down ] |> at 2 True
                    , \_ -> open |> keys [ Down, Right, Left ] |> at 1 False
                    , \_ -> open |> keys [ Down, Right, Up ] |> at 0 False
                    , \_ -> open |> keys [ Down, Right, End ] |> at 5 False
                    , \_ -> open |> keys [ Down, Right, Away ] |> .menu |> Expect.equal Menus.Closed
                    ]
                    ()
        , test "Space on a pin presses it, and the menu stays, on that row where it is now" <|
            \_ ->
                open
                    |> keys [ End, Up, Right, Press ]
                    |> Expect.all
                        [ labels >> Expect.equal [ "All docs", "View v3", "View v4", "View v1", "View v2" ]
                        , at 2 True
                        , step (PinSaid AView "v4" True (Err Api.NetworkError)) >> Expect.all [ labels >> Expect.equal [ "All docs", "View v3", "View v1", "View v2", "View v4" ], at 4 True ]
                        ]
        , test "pinned in another tab while it is open: the focus keeps its row" <|
            \_ ->
                open
                    |> keys [ Down, Down ]
                    |> Docs.pinHeard context { thing = AView, slug = "v4", pinned = True, doc = Nothing }
                    |> Tuple.first
                    |> Expect.all [ labels >> Expect.equal [ "All docs", "View v3", "View v4", "View v1", "View v2" ], at 3 False ]
        ]


heads : Test
heads =
    let
        doc =
            { slug = "a", title = "The a", body = "b", tags = [], version = 2, latest = 2, orientation = False, deleted = False, why = "w", by = { kind = "user", id = Nothing, name = "Ann", role = Nothing, for = Nothing }, atMs = 0, questions = [], mentions = [], links = [], pinned = Just { at = 0, found = True } }

        at route d =
            start DocList
                |> Docs.show context route
                |> Tuple.first
                |> step
                    (GotDoc
                        ( "a"
                        , case route of
                            DocVersion _ n ->
                                Just n

                            _ ->
                                Nothing
                        )
                        (Ok d)
                    )

        none =
            detail >> Query.findAll [ id "av-doc-pin" ] >> Query.count (Expect.equal 0)
    in
    describe "what is open"
        [ test "a doc: its pin beside Edit, as its own answer says, and its row with it" <|
            \_ ->
                Expect.all
                    [ detail >> pinIs True "av-doc-pin"
                    , detail >> Query.has [ id "av-doc-edit" ]
                    , rowsAre [ "d", "z", "a", "orientation", "b", "c" ]
                    , detail >> Query.find [ id "av-doc-pin" ] >> Event.simulate Event.click >> Event.expect (Pin ADoc "a" False "av-doc-pin")
                    , step (Pin ADoc "a" False "av-doc-pin") >> detail >> pinIs False "av-doc-pin"
                    ]
                    (at (DocPage "a") doc)
        , test "an old version and the history have it; a deleted doc, and the editor, do not" <|
            \_ ->
                let
                    history deleted =
                        start DocList
                            |> Docs.show context (DocHistory "a")
                            |> Tuple.first
                            |> step (GotHistory "a" (Ok { slug = "a", title = "The a", latest = 2, versions = [], more = Nothing, deleted = deleted, pinned = Just { at = 0, found = True } }))
                in
                Expect.all
                    [ \_ -> at (DocVersion "a" 1) { doc | version = 1 } |> detail |> pinIs True "av-doc-pin"
                    , \_ -> history False |> detail |> pinIs True "av-doc-pin"
                    , \_ -> history True |> none
                    , \_ -> at (DocPage "a") { doc | deleted = True } |> none
                    , \_ -> at (DocEdit "a") doc |> none
                    ]
                    ()
        , test "a view: beside its name; All docs has none" <|
            \_ ->
                Expect.all
                    [ \_ -> start (DocView "v3" Nothing) |> column |> pinIs True "av-view-pin"
                    , \_ -> start (DocView "v1" Nothing) |> column |> Query.find [ id "av-view-pin" ] |> Query.has [ aria "label" "Pin View v1" ]
                    , \_ -> start DocList |> column |> Query.findAll [ id "av-view-pin" ] |> Query.count (Expect.equal 0)
                    ]
                    ()
        ]


refusals : Test
refusals =
    let
        said thing on e =
            Docs.pinRefused (PinSaid thing "a" on (Err e))
    in
    describe "said and refused"
        [ test "why a pin is back as it was" <|
            \_ ->
                [ said ADoc True (Api.ApiError { code = "pins_full", message = "You can pin 30 docs at most: unpin one first." })
                , said ADoc False Api.NetworkError
                , said AView True (Api.ApiError { code = "not_found", message = "Not found" })
                , Docs.pinRefused (Pin ADoc "a" True "x")
                ]
                    |> Expect.equal
                        [ Just "Not pinned. You can pin 30 docs at most: unpin one first."
                        , Just ("Still pinned. " ++ Api.errorMessage Api.NetworkError)
                        , Just "Not pinned. That view is gone."
                        , Nothing
                        ]
        , test "a pin as its door and the lobby say it" <|
            \_ ->
                [ """{"kind":"doc","slug":"a","pinned":false,"doc":null}""", """{"kind":"view","slug":"v","pinned":true,"doc":null}""" ]
                    |> List.map (D.decodeString Docs.pressDecoder >> Result.toMaybe)
                    |> Expect.equal [ Just { thing = ADoc, slug = "a", pinned = False, doc = Nothing }, Just { thing = AView, slug = "v", pinned = True, doc = Nothing } ]
        ]
