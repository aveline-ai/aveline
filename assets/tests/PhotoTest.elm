module PhotoTest exposing (suite)

{-| People's photos: how a person is shown (`Ui.Person`), which square of a
picture is taken (`Photo.Crop`), the dialog (`Photo`), and what a change
heard live does to an open page (docs/client.md, "A person's photo").
-}

import Api
import Dict
import Expect
import Fuzz exposing (Fuzzer)
import Html
import Html.Attributes
import Json.Encode as E
import Photo exposing (Msg(..), Out(..))
import Photo.Crop as Crop exposing (Crop)
import Session exposing (Session)
import Test exposing (Test, describe, fuzz, fuzz2, fuzz3, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector exposing (attribute, class, id, tag, text)
import Ui.Person as Person
import Workspace.Api as W
import Workspace.Config as Config
import Workspace.Http as Http
import Workspace.Page as Page exposing (Msg(..))
import Workspace.PersonCard as PersonCard
import Workspace.Route as Route
import Workspace.Since as Since
import Workspace.Team as Team


suite : Test
suite =
    describe "People's photos" [ shown, crops, dialog, live, card ]



-- A person, shown


shown : Test
shown =
    describe "Ui.Person"
        [ test "with no photo: the initial on their colour, nothing to load, passed over by a screen reader" <|
            \_ ->
                Person.view Person.S24 { id = "u-1", name = "maya", src = Nothing, online = False }
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.has [ text "M", class "is-24", attribute (Html.Attributes.attribute "aria-hidden" "true") ]
                        , Query.hasNot [ class "has-photo" ]
                        , Query.findAll [ tag "img" ] >> Query.count (Expect.equal 0)
                        ]
        , test "wherever one is shown it opens their card under a mouse; the reader's own and the card's do not" <|
            \_ ->
                let
                    maya =
                        { id = "u-1", name = "maya", src = Nothing, online = False }

                    hovers =
                        attribute (Html.Attributes.attribute "data-hovers" "u-1")
                in
                Expect.all
                    [ \_ -> Person.view Person.S18 maya |> Query.fromHtml |> Query.has [ hovers, attribute (Html.Attributes.attribute "data-hovers-name" "maya") ]
                    , \_ -> Person.still Person.Large maya |> Query.fromHtml |> Query.hasNot [ hovers ]
                    ]
                    ()
        , test "with a photo: it, at the box's own size, with no words of its own, and the initial still under it" <|
            \_ ->
                Person.view Person.S96 { id = "u-1", name = "maya", src = Just "/papi/me/photo/7", online = False }
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.has [ text "M", class "has-photo", class "is-96" ]
                        , Query.find [ tag "img" ]
                            >> Query.has
                                [ attribute (Html.Attributes.src "/papi/me/photo/7")
                                , attribute (Html.Attributes.alt "")
                                , attribute (Html.Attributes.width 96)
                                , attribute (Html.Attributes.height 96)
                                ]
                        ]
        , test "the letter is the name's first, whatever it starts with" <|
            \_ -> List.map Person.initial [ "maya", " ann", "Élodie", "42", "" ] |> Expect.equal [ "M", "A", "É", "4", "" ]
        , test "an emoji is taken whole: one of two units, a flag, a skin tone, a joined family, a keycap, one with a selector" <|
            \_ ->
                [ "🚀 Rockets", "🇨🇦 Canada", "👍🏽 ok", "👨\u{200D}👩\u{200D}👧 home", "1️⃣ first", "❤️ heart" ]
                    |> List.map Person.initial
                    |> Expect.equal [ "🚀", "🇨🇦", "👍🏽", "👨\u{200D}👩\u{200D}👧", "1️⃣", "❤️" ]
        , test "a letter keeps its accent written apart; one regional indicator alone is itself; a joiner at the end is left out" <|
            \_ ->
                [ "élodie", "🇨anada", "👨\u{200D}" ]
                    |> List.map Person.initial
                    |> Expect.equal [ "É", "🇨", "👨" ]
        , test "a capital that would be longer is not taken: the letter as written" <|
            \_ -> List.map Person.initial [ "ßtraße", "ŉ", "ǆ" ] |> Expect.equal [ "ß", "ŉ", "Ǆ" ]
        , fuzz Fuzz.string "the colour is the account's alone, one of six" <|
            \some -> Person.hue some |> Expect.all [ Expect.atLeast 0, Expect.lessThan 6, Expect.equal (Person.hue some) ]
        , test "colours do not bunch: sixty ids use all six" <|
            \_ ->
                List.range 1 60
                    |> List.map (\n -> ( Person.hue ("0000-" ++ String.fromInt (n * 7919)), () ))
                    |> Dict.fromList
                    |> Dict.size
                    |> Expect.equal 6
        ]



-- The square


{-| A crop as a reader could have made it: a picture of any shape, zoomed and
moved anyhow.
-}
crop : Fuzzer Crop
crop =
    Fuzz.map5 (\w h z x y -> Crop.start w h |> Crop.zoomTo z { x = x, y = y } |> Crop.move { x = y, y = x })
        (Fuzz.floatRange 1 4096)
        (Fuzz.floatRange 1 4096)
        (Fuzz.floatRange 0.5 6)
        (Fuzz.floatRange -2 2)
        (Fuzz.floatRange -2 2)


point : Fuzzer Crop.Point
point =
    Fuzz.map2 Crop.Point (Fuzz.floatRange -1 2) (Fuzz.floatRange -1 2)


near : Float -> Float -> Expect.Expectation
near =
    Expect.within (Expect.Absolute 0.01)


inside : Crop -> Expect.Expectation
inside c =
    Expect.all
        [ \_ -> Expect.atLeast 0 c.x
        , \_ -> Expect.atLeast 0 c.y
        , \_ -> Expect.atMost (c.width + 0.01) (c.x + c.side)
        , \_ -> Expect.atMost (c.height + 0.01) (c.y + c.side)
        , \_ -> Expect.atLeast 1 (Crop.zoom c + 0.0001)
        , \_ -> Expect.atMost Crop.maxZoom (Crop.zoom c - 0.0001)
        ]
        ()


crops : Test
crops =
    describe "Photo.Crop"
        [ test "it starts as the largest square, in the middle" <|
            \_ ->
                [ Crop.start 400 300, Crop.start 300 400, Crop.start 10 10 ]
                    |> List.map (\c -> ( c.x, c.y, c.side ))
                    |> Expect.equal [ ( 50, 0, 300 ), ( 0, 50, 300 ), ( 0, 0, 10 ) ]
        , fuzz3 crop point (Fuzz.floatRange -3 9) "whatever is done, the square stays on the picture, and no nearer than it may" <|
            \c by z ->
                Expect.all
                    [ \_ -> inside c
                    , \_ -> inside (Crop.move by c)
                    , \_ -> inside (Crop.zoomTo z by c)
                    , \_ -> inside (Crop.drag 1 by ( Crop.free |> Crop.press 1 { x = 0.2, y = 0.3 } |> Crop.press 2 { x = 0.7, y = 0.9 }, c ) |> Tuple.second)
                    ]
                    ()
        , test "zooming holds what is under the pointer" <|
            \_ ->
                let
                    before =
                        Crop.start 1000 1000

                    at =
                        { x = 0.25, y = 0.75 }

                    under c =
                        ( c.x + at.x * c.side, c.y + at.y * c.side )
                in
                under (Crop.zoomTo 3 at before) |> Expect.all [ Tuple.first >> near 250, Tuple.second >> near 750 ]
        , test "one pointer carries the picture with it; at its edge it stops" <|
            \_ ->
                let
                    half =
                        Crop.start 1000 1000 |> Crop.zoomTo 2 { x = 0.5, y = 0.5 }

                    drag to =
                        Crop.drag 1 to ( Crop.press 1 { x = 0.5, y = 0.5 } Crop.free, half ) |> Tuple.second |> (\c -> ( c.x, c.y ))
                in
                ( drag { x = 0.6, y = 0.4 }, drag { x = 9, y = 9 } ) |> Expect.equal ( ( 200, 300 ), ( 0, 0 ) )
        , test "a pointer that never pressed (a mouse passing over) moves nothing, nor one let go" <|
            \_ ->
                let
                    c =
                        Crop.start 900 400

                    released =
                        Crop.free |> Crop.press 1 { x = 0, y = 0 } |> Crop.lift 1
                in
                ( Crop.drag 1 { x = 1, y = 1 } ( Crop.free, c ), Crop.drag 1 { x = 1, y = 1 } ( released, c ) )
                    |> Expect.equal ( ( Crop.free, c ), ( released, c ) )
        , test "two fingers spreading zoom; a third holds nothing" <|
            \_ ->
                let
                    hands =
                        Crop.free |> Crop.press 1 { x = 0.4, y = 0.5 } |> Crop.press 2 { x = 0.6, y = 0.5 } |> Crop.press 3 { x = 0, y = 0 }

                    ( _, spread ) =
                        ( hands, Crop.start 800 800 ) |> Crop.drag 1 { x = 0.3, y = 0.5 } |> Crop.drag 2 { x = 0.7, y = 0.5 }
                in
                Expect.all
                    [ \_ -> Dict.size hands |> Expect.equal 2
                    , \_ -> near 2 (Crop.zoom spread)
                    , \_ -> near 200 spread.x
                    ]
                    ()
        , test "the keys: arrows carry the picture their way, plus and minus zoom and come back, others are not its own" <|
            \_ ->
                let
                    c =
                        Crop.start 1000 1000 |> Crop.zoomTo 2 { x = 0.5, y = 0.5 }

                    press name =
                        Crop.key { key = name, shift = False } c
                in
                Expect.all
                    [ \_ -> press "ArrowRight" |> Maybe.map .x |> Expect.equal (Just 225)
                    , \_ -> press "ArrowUp" |> Maybe.map .y |> Expect.equal (Just 275)
                    , \_ -> Crop.key { key = "ArrowRight", shift = True } c |> Maybe.map .x |> Expect.equal (Just 245)
                    , \_ -> press "+" |> Maybe.andThen (Crop.key { key = "-", shift = False }) |> Maybe.map (Crop.zoom >> near 2) |> Maybe.withDefault (Expect.fail "no key")
                    , \_ -> List.map press [ "Tab", "Enter", "Escape", "a" ] |> Expect.equal [ Nothing, Nothing, Nothing, Nothing ]
                    ]
                    ()
        , fuzz2 crop (Fuzz.floatRange 0 1) "what a preview draws is the square: its corners fall on the box's" <|
            \c along ->
                let
                    at =
                        Crop.place c

                    -- Where a point of the picture falls across a box 100 wide
                    across x =
                        at.width * (x / c.width) - at.width * at.left / 100
                in
                near (100 * along) (across (c.x + along * c.side))
        ]



-- The dialog


session : Session
session =
    { csrf = "c", me = Just { signedIn = True, username = Just "sam", workspaces = [], id = Just "sam", photo = Nothing }, signup = Session.SignupOpen }


told : List ( String, E.Value ) -> Photo.Msg
told fields =
    Heard (E.object fields)


opened : Photo.Msg
opened =
    told [ ( "kind", E.string "opened" ), ( "url", E.string "blob:1" ), ( "width", E.int 800 ), ( "height", E.int 600 ) ]


opening : Photo.Msg
opening =
    told [ ( "kind", E.string "opening" ) ]


refused : String -> Int -> Photo.Msg
refused why bytes =
    told [ ( "kind", E.string "refused" ), ( "why", E.string why ), ( "bytes", E.int bytes ) ]


asked : Config.Asked
asked =
    { visit = 3, at = 5 }


run : List Photo.Msg -> Photo.Model -> ( Photo.Model, List Photo.Out )
run msgs model =
    List.foldl
        (\msg ( m, outs ) ->
            let
                ( next, _, out ) =
                    Photo.update { session = session, asked = asked } msg m
            in
            ( next, outs ++ List.filter ((/=) NoOut) [ out ] )
        )
        ( model, [] )
        msgs


drawn : Photo.Model -> Query.Single Photo.Msg
drawn model =
    Html.div [] [ Photo.view { me = { id = "sam", name = "sam", src = Nothing, online = False }, role = Just "OWNER" } model ] |> Query.fromHtml


dialog : Test
dialog =
    describe "Photo"
        [ test "nothing until a file is chosen; then the picture, its zoom and how it will look" <|
            \_ ->
                Expect.all
                    [ \_ -> run [] Photo.init |> Tuple.first |> Photo.isOpen |> Expect.equal False
                    , \_ -> run [ opened ] Photo.init |> Tuple.first |> Photo.isOpen |> Expect.equal False
                    , \_ -> run [ opening ] Photo.init |> Tuple.first |> drawn |> Query.has [ text "Opening your picture" ]
                    , \_ ->
                        run [ opening, opened ] Photo.init
                            |> Tuple.first
                            |> drawn
                            |> Expect.all
                                [ Query.has [ id "photo-stage", id "photo-zoom", text "How you will look.", text "OWNER" ]
                                , Query.findAll [ tag "img" ] >> Query.count (Expect.equal 3)
                                ]
                    ]
                    ()
        , test "a file not opened is refused in plain words, with what would be" <|
            \_ ->
                [ ( refused "type" 10, [ "That file is not a picture", "Choose a PNG, JPEG or WebP." ] )
                , ( refused "bytes" 33200000, [ "That picture is too big", "It is 34 MB. Choose one of 20 MB or less." ] )
                , ( refused "pixels" 10, [ "That picture is too big", "Choose one of 40 megapixels or less." ] )
                , ( refused "heic" 10, [ "This browser can't open HEIC" ] )
                , ( refused "unreadable" 10, [ "That picture can't be opened" ] )
                ]
                    |> List.map
                        (\( line, words ) _ ->
                            run [ opening, line ] Photo.init |> Tuple.first |> drawn |> Query.has (text "Choose another" :: List.map text words)
                        )
                    |> (\checks -> Expect.all checks ())
        , test "a save refused keeps the picture, says so, and may be tried again; what is being saved does not move" <|
            \_ ->
                let
                    ( busy, _ ) =
                        run [ opening, opened, Save, Keyed { key = "ArrowDown", shift = False } ] Photo.init

                    ( failed, outs ) =
                        run [ told [ ( "kind", E.string "uncut" ) ] ] busy
                in
                Expect.all
                    [ \_ -> drawn busy |> Query.find [ id "photo-yes" ] |> Query.has [ attribute (Html.Attributes.disabled True), attribute (Html.Attributes.attribute "aria-busy" "true") ]
                    , \_ -> drawn busy |> Query.find [ id "photo-zoom" ] |> Query.has [ attribute (Html.Attributes.disabled True) ]
                    , \_ -> drawn failed |> Query.has [ text "Couldn't save your photo. Try again.", id "photo-stage" ]
                    , \_ -> drawn failed |> Query.find [ id "photo-yes" ] |> Query.has [ attribute (Html.Attributes.disabled False) ]
                    , \_ -> Expect.equal [] outs
                    ]
                    ()
        , test "keys pressed faster than the page is drawn each count" <|
            \_ ->
                let
                    plus =
                        Keyed { key = "+", shift = False }
                in
                run [ opening, opened, plus, plus ] Photo.init
                    |> Tuple.first
                    |> drawn
                    |> Query.find [ id "photo-zoom" ]
                    |> Query.has [ attribute (Html.Attributes.value "121") ]
        , test "removing is asked, and done once the server has" <|
            \_ ->
                let
                    ( waiting, _ ) =
                        run [ Remove, Remove ] (Photo.ask Photo.init)

                    ( done, outs ) =
                        run [ Done 1 asked (Ok Nothing) ] waiting
                in
                Expect.all
                    [ \_ -> Photo.ask Photo.init |> drawn |> Query.has [ text "Your initial shows instead, in every workspace.", text "Keep it" ]
                    , \_ -> waiting.sent |> Expect.equal 1
                    , \_ -> Photo.isOpen done |> Expect.equal False
                    , \_ -> outs |> Expect.equal [ Changed asked Nothing ]
                    , \_ -> run [ Done 1 asked (Err Api.NetworkError) ] waiting |> Tuple.first |> drawn |> Query.has [ text "Couldn't remove your photo. Try again." ]
                    ]
                    ()
        , test "a change whose dialog was closed still counts, and never closes or fails the one open by then" <|
            \_ ->
                let
                    ( gone, _ ) =
                        run [ Remove, Close ] (Photo.ask Photo.init)

                    ( again, _ ) =
                        run [ opening, opened ] gone
                in
                Expect.all
                    [ \_ -> run [ Done 1 asked (Ok (Just 9)) ] gone |> Tuple.second |> Expect.equal [ Changed asked (Just 9) ]
                    , \_ -> run [ Done 1 asked (Ok (Just 9)) ] again |> Tuple.first |> drawn |> Query.has [ id "photo-stage" ]
                    , \_ -> run [ Done 1 asked (Err Api.NetworkError) ] again |> Tuple.first |> drawn |> Query.hasNot [ text "Couldn't save your photo. Try again." ]
                    ]
                    ()
        , test "of two answers come in the wrong order the one sent last stays" <|
            \_ ->
                run [ Done 2 asked (Ok (Just 8)), Done 1 asked (Ok (Just 7)) ] { dialog = Nothing, sent = 2, done = 0 }
                    |> Tuple.second
                    |> Expect.equal [ Changed asked (Just 8) ]
        ]



-- Live


people : List W.Someone
people =
    [ { id = "sam", name = "sam", photo = Just 1, zone = Nothing, role = "member", joinedAt = 0, invitedBy = Nothing }, { id = "kim", name = "kim", photo = Nothing, zone = Nothing, role = "member", joinedAt = 0, invitedBy = Nothing } ]


step : Page.Msg -> Page.Model -> Page.Model
step msg model =
    Page.update msg model |> (\( next, _, _ ) -> next)


thread : W.Thread
thread =
    { id = 7, title = "Prompts", lastMessageMs = 0, lastMessageId = 3, unread = 0, status = Nothing, needsYou = False, preview = Nothing, archived = False, agent = Nothing, startedBy = Nothing, starterAgent = Nothing, messages = 0, releases = 0, participants = [ { id = "kim", name = "kim" }, { id = "gone", name = "gone" } ], pinned = False }


listed : Int -> List W.Someone -> Page.Msg
listed at found =
    GotListing at (Ok { role = "owner", me = "sam", shortcuts = [], records = [], threads = [ thread ], more = Nothing, people = found })


hears : String -> Maybe Int -> Page.Model -> Page.Model
hears user version =
    step
        (Incoming
            (E.object
                [ ( "type", E.string "activity" )
                , ( "payload"
                  , E.object
                        [ ( "kind", E.string "photo" )
                        , ( "user_id", E.string user )
                        , ( "photo", Maybe.map E.int version |> Maybe.withDefault E.null )
                        ]
                  )
                ]
            )
        )


page : Page.Model
page =
    Page.init Config.defaults Route.Inbox |> Tuple.first |> step (listed 0 people)


photos : Page.Model -> List (Maybe Int)
photos model =
    List.map .photo model.people


live : Test
live =
    describe "A photo heard live"
        [ test "shows at once on every row of theirs, and goes as it is removed" <|
            \_ ->
                let
                    seen model =
                        Html.div [] [ Page.view model ] |> Query.fromHtml |> Query.findAll [ attribute (Html.Attributes.src "/papi/workspaces/acme/people/kim/photo/9") ]

                    here model =
                        { model | config = (\c -> { c | apiBase = "/papi/workspaces/acme" }) model.config }
                in
                Expect.all
                    [ here >> seen >> Query.count (Expect.equal 0)
                    , here >> hears "kim" (Just 9) >> seen >> Query.count (Expect.equal 1)
                    , here >> hears "kim" (Just 9) >> hears "kim" Nothing >> seen >> Query.count (Expect.equal 0)
                    ]
                    page
        , test "stays when a list sent before it lands after; one sent after it is taken" <|
            \_ ->
                let
                    sent =
                        Since.now page.since

                    heard =
                        hears "kim" (Just 9) page
                in
                ( heard |> step (listed sent people) |> photos
                , heard |> step (listed (Since.now heard.since) people) |> photos
                )
                    |> Expect.equal ( [ Just 1, Just 9 ], [ Just 1, Nothing ] )
        , test "is kept for a page that has no people yet" <|
            \_ ->
                Page.init Config.defaults Route.Inbox
                    |> Tuple.first
                    |> hears "sam" (Just 4)
                    |> step (listed 0 people)
                    |> Page.ownPhoto
                    |> Expect.equal (Just ( "sam", Just 4 ))
        , test "beats the answer to a change of one's own sent before it, not to one sent after" <|
            \_ ->
                let
                    before =
                        Page.photoAsk page

                    heard =
                        hears "sam" (Just 12) page
                in
                ( Page.photoIs before "sam" (Just 11) heard |> Page.ownPhoto
                , Page.photoIs (Page.photoAsk heard) "sam" Nothing heard |> Page.ownPhoto
                )
                    |> Expect.equal ( Just ( "sam", Just 12 ), Just ( "sam", Nothing ) )
        , test "someone who left has their initial, in the list and the thread" <|
            \_ ->
                Page.view page
                    |> Query.fromHtml
                    |> Query.find [ attribute (Html.Attributes.attribute "data-person" "gone") ]
                    |> Expect.all [ Query.has [ text "G" ], Query.hasNot [ class "has-photo" ] ]
        , test "told who is here changed, the list is read again, and an unknown answer to that is the reader's own leaving" <|
            \_ ->
                let
                    hearing : String -> Page.Model -> Page.Model
                    hearing kind =
                        step (Incoming (E.object [ ( "type", E.string "activity" ), ( "payload", E.object [ ( "kind", E.string kind ), ( "thread_id", E.int 0 ) ] ) ]))

                    heard =
                        hearing "members" page

                    readAt =
                        Since.now heard.since

                    unknown at model =
                        Page.update (GotListing at (Err (Http.ApiError { code = "not_found", message = "" }))) model |> (\( _, _, out ) -> out)
                in
                Expect.all
                    [ \_ -> (readAt > Since.now page.since) |> Expect.equal True
                    , \_ -> heard |> unknown readAt |> Expect.equal Page.Gone
                    , \_ -> heard |> unknown (readAt - 1) |> Expect.equal Page.NotFound
                    , \_ -> page |> unknown (Since.now page.since) |> Expect.equal Page.NotFound
                    , \_ -> heard |> step (GotListing readAt (Err Http.NetworkError)) |> .leaving |> Expect.equal False
                    ]
                    ()
        , test "Team shows what the page has heard, over its own older list" <|
            \_ ->
                let
                    member =
                        { id = "kim", name = "kim", role = "member", joinedAt = 0, invitedBy = Nothing, photo = Just 2, zone = Nothing }
                in
                Page.init Config.defaults (Route.TeamMember "kim")
                    |> Tuple.first
                    |> step (listed 0 people)
                    |> step (TeamMsg (Team.GotMembers (Ok [ member ])))
                    |> hears "kim" (Just 9)
                    |> Page.view
                    |> Query.fromHtml
                    |> Query.find [ id "av-member-page" ]
                    |> Query.find [ tag "img" ]
                    |> Query.has [ attribute (Html.Attributes.src (Config.defaults.apiBase ++ "/people/kim/photo/9")) ]
        ]



-- Their card


card : Test
card =
    let
        kim =
            { id = "kim", name = "kim", photo = Just 4, zone = Nothing, role = "owner", joinedAt = 1794009600000, invitedBy = Just "sam" }

        said id_ who =
            { id = id_, threadId = 7, kind = "text", author = W.Person { id = who, name = who, role = Just "member" }, body = "hello", replies = [], card = Nothing, images = [], at = 1000 * id_, clientRef = Nothing, aside = False, tags = [], reactions = [], refs = [], handoverRef = Nothing, links = [], form = Nothing, answersTo = Nothing, grid = Nothing, review = Nothing, archive = Nothing, archiveTap = Nothing }

        read here =
            GotThread 0 (Ok { role = "owner", me = "sam", thread = thread, shortcuts = [], messages = [ said 1 "kim", said 2 "gone", said 3 "sam" ], more = False, people = here, reactionKinds = [], docEvents = [], searchEvents = [], record = Nothing })

        inThread =
            Page.init Config.defaults (Route.Thread 7) |> Tuple.first |> step (read (kim :: people))

        press id_ from =
            step (CardMsg (PersonCard.Placed { id = id_, name = id_, from = Just from, spot = { x = 100, y = 200, w = 90, h = 24, left = 100, right = 190, vw = 1280, vh = 800, floor = 800 } }))

        mouse said_ =
            step (Incoming (E.object [ ( "type", E.string "person" ), ( "payload", said_ ) ]))

        gone =
            E.object [ ( "on", E.string "gone" ) ]

        -- The mouse rests on them: the first thing heard, so the wait that
        -- ends is the first.
        rest who =
            mouse
                (E.object
                    [ ( "on", E.string "person" )
                    , ( "id", E.string who )
                    , ( "name", E.string who )
                    , ( "spot", E.object (List.map (Tuple.mapSecond E.float) [ ( "x", 100 ), ( "y", 200 ), ( "w", 90 ), ( "h", 24 ), ( "left", 100 ), ( "right", 190 ), ( "vw", 1280 ), ( "vh", 800 ), ( "floor", 800 ) ]) )
                    ]
                )
                >> step (HoverDue 1)

        onPage model =
            Page.view model |> Query.fromHtml

        theCard model =
            onPage model |> Query.find [ id "av-person-card" ]

        none model =
            onPage model |> Query.findAll [ id "av-person-card" ] |> Query.count (Expect.equal 0)
    in
    describe "A person's card"
        [ test "their picture and name are one button, the reader's own messages have none" <|
            \_ ->
                onPage inThread
                    |> Expect.all
                        [ Query.find [ id "av-person-1" ] >> Query.has [ tag "button", class "is-24", text "kim", attribute (Html.Attributes.attribute "aria-expanded" "false") ]
                        , Query.find [ id "av-person-1" ] >> Event.simulate Event.click >> Event.expect (CardMsg (PersonCard.Pressed { id = "kim", name = "kim" } "av-person-1"))
                        , Query.findAll [ id "av-person-3" ] >> Query.count (Expect.equal 0)
                        ]
        , test "it says who they are here now, whole as it opens, and the way to them in Team" <|
            \_ ->
                press "kim" "av-person-1" inThread
                    |> Expect.all
                        [ theCard
                            >> Query.has
                                [ text "kim"
                                , text "OWNER"
                                , text "Here since 7 November 2026"
                                , text "Invited by sam"
                                , attribute (Html.Attributes.src (Config.defaults.apiBase ++ "/people/kim/photo/4"))
                                , attribute (Html.Attributes.attribute "aria-label" "kim")
                                ]
                        , theCard >> Query.find [ id "av-person-team" ] >> Query.has [ attribute (Html.Attributes.href (Route.toPath Config.defaults.pageBase (Route.TeamMember "kim"))) ]
                        , onPage >> Query.find [ id "av-person-1" ] >> Query.has [ attribute (Html.Attributes.attribute "aria-expanded" "true") ]
                        ]
        , test "someone who left: their initial, and that; nothing else is claimed" <|
            \_ ->
                press "gone" "av-person-2" inThread
                    |> theCard
                    |> Expect.all
                        [ Query.has [ text "G", text "No longer in this workspace" ]
                        , Query.hasNot [ text "MEMBER" ]
                        , Query.findAll [ tag "a" ] >> Query.count (Expect.equal 0)
                        , Query.findAll [ tag "img" ] >> Query.count (Expect.equal 0)
                        ]
        , test "open, it follows what is heard: another photo, another role, gone" <|
            \_ ->
                press "kim" "av-person-1" inThread
                    |> Expect.all
                        [ hears "kim" (Just 9) >> theCard >> Query.has [ attribute (Html.Attributes.src (Config.defaults.apiBase ++ "/people/kim/photo/9")) ]
                        , step (listed 0 [ { kim | role = "member" } ]) >> theCard >> Query.has [ text "MEMBER" ]
                        , step (listed 0 people) >> theCard >> Query.has [ text "MEMBER" ]
                        , step (listed 0 (List.filter (\p -> p.id == "sam") people)) >> theCard >> Query.has [ text "No longer in this workspace" ]
                        ]
        , test "another name is at the head of what they wrote before, and on their open card; who left keeps theirs" <|
            \_ ->
                press "kim" "av-person-1" inThread
                    |> step (listed 0 [ { kim | name = "wilhelmina" } ])
                    |> Expect.all
                        [ onPage >> Query.find [ id "av-person-1" ] >> Query.has [ text "wilhelmina", text "W" ]
                        , theCard >> Query.has [ text "wilhelmina" ]
                        , onPage >> Query.find [ id "av-person-2" ] >> Query.has [ text "gone" ]
                        ]
        , test "under a mouse it is the same card, with no focus, no layer over the page and no word to a screen reader" <|
            \_ ->
                rest "kim" inThread
                    |> Expect.all
                        [ theCard
                            >> Query.has
                                [ text "kim"
                                , text "Here since 7 November 2026"
                                , attribute (Html.Attributes.src (Config.defaults.apiBase ++ "/people/kim/photo/4"))
                                , attribute (Html.Attributes.attribute "aria-hidden" "true")
                                ]
                        , theCard >> Query.hasNot [ attribute (Html.Attributes.attribute "role" "dialog") ]
                        , theCard >> Query.find [ id "av-person-team" ] >> Query.has [ attribute (Html.Attributes.tabindex -1) ]
                        , onPage >> Query.findAll [ class "av-person-scrim" ] >> Query.count (Expect.equal 0)
                        , onPage >> Query.find [ id "av-person-1" ] >> Query.has [ attribute (Html.Attributes.attribute "aria-expanded" "false") ]
                        ]
        , test "a press pins the one under the mouse; pinned, the mouse neither swaps nor closes it; closed, nothing comes back" <|
            \_ ->
                rest "kim" inThread
                    |> press "kim" "av-person-1"
                    |> Expect.all
                        [ theCard >> Query.has [ attribute (Html.Attributes.attribute "role" "dialog") ]
                        , mouse gone >> theCard >> Query.has [ text "kim" ]
                        , rest "sam" >> theCard >> Query.has [ attribute (Html.Attributes.attribute "aria-label" "kim") ]
                        , rest "sam" >> step (CardMsg PersonCard.Closed) >> none
                        ]
        , test "under a mouse, a scroll and another address put it away; nobody is called gone before the people are read" <|
            \_ ->
                Expect.all
                    [ \_ -> rest "kim" inThread |> mouse gone |> none
                    , \_ -> rest "kim" inThread |> Page.open (Route.TeamMember "kim") |> Tuple.first |> none
                    , \_ -> Page.init Config.defaults (Route.Thread 7) |> Tuple.first |> rest "kim" |> none
                    ]
                    ()
        , test "the time where they are, once a browser of theirs has said it; no line before" <|
            \_ ->
                let
                    clocks =
                        theCard >> Query.findAll [ tag "av-local-time" ]
                in
                press "kim" "av-person-1" inThread
                    |> Expect.all
                        [ clocks >> Query.count (Expect.equal 0)
                        , step (listed 0 [ { kim | zone = Just "Asia/Kolkata" } ]) >> clocks >> Query.first >> Query.has [ attribute (Html.Attributes.attribute "zone" "Asia/Kolkata") ]
                        ]
        , test "Escape, a press beside it and another address close it" <|
            \_ ->
                press "kim" "av-person-1" inThread
                    |> Expect.all
                        [ step Escape >> none
                        , onPage >> Query.find [ class "av-person-scrim" ] >> Event.simulate Event.click >> Event.expect (CardMsg PersonCard.Closed)
                        , step (CardMsg PersonCard.Closed) >> none
                        , Page.open (Route.TeamMember "kim") >> Tuple.first >> none
                        ]
        ]
