module PinsOrderTest exposing (suite)

{-| What is pinned, whatever order things come in (`Workspace.Pins`): a
reader, the server, another tab of the same reader's, and between them
asks, answers, the lobby's words and reads, each taking its own time. The
lobby's come in the order things were done; nothing else is in any order.
Once all has come, the page has what the server has.
-}

import Expect
import Fuzz exposing (Fuzzer)
import Set exposing (Set)
import Test exposing (Test, describe, fuzz2)
import Workspace.Pins as Pins exposing (Pins)


type alias World =
    { pins : Pins Row
    , server : Set String

    -- On their way to the server, and from it.
    , asks : List ( String, Bool )
    , reads : List ( Int, What )
    , answers : List ( String, Bool )
    , words : List ( String, Bool )
    , found : List ( Int, What, Set String )
    }


type alias Row =
    { slug : String }


type What
    = All
    | One String


{-| `Int`s pick which of those on their way, or which thing.
-}
type Step
    = Press Int Bool
    | OtherTab Int Bool
    | ReadAll
    | ReadOne Int
    | Done Int
    | Refused Int
    | Served Int
    | Answered Int
    | Word
    | Found Int


start : World
start =
    { pins = Pins.came { at = 0, found = [ row "b" ] } Pins.start
    , server = Set.singleton "b"
    , asks = []
    , reads = []
    , answers = []
    , words = []
    , found = []
    }


row : String -> ( String, Maybe Row )
row slug =
    ( slug, Just { slug = slug } )


thing : Int -> String
thing n =
    case modBy 3 n of
        0 ->
            "a"

        1 ->
            "b"

        _ ->
            "c"


take : Int -> List a -> Maybe ( a, List a )
take n all =
    let
        i =
            modBy (max 1 (List.length all)) n
    in
    List.drop i all |> List.head |> Maybe.map (\it -> ( it, List.take i all ++ List.drop (i + 1) all ))


put : String -> Bool -> Set String -> Set String
put slug on =
    if on then
        Set.insert slug

    else
        Set.remove slug


step : Step -> World -> World
step it w =
    let
        with all next =
            Maybe.map next all |> Maybe.withDefault w
    in
    case it of
        Press n on ->
            case Pins.press (thing n) on Nothing w.pins of
                ( pins, True ) ->
                    { w | pins = pins, asks = w.asks ++ [ ( thing n, on ) ] }

                ( pins, False ) ->
                    { w | pins = pins }

        OtherTab n on ->
            { w | server = put (thing n) on w.server, words = w.words ++ [ ( thing n, on ) ] }

        ReadAll ->
            { w | reads = w.reads ++ [ ( Pins.now w.pins, All ) ] }

        ReadOne n ->
            { w | reads = w.reads ++ [ ( Pins.now w.pins, One (thing n) ) ] }

        Done n ->
            with (take n w.asks) <|
                \( ( slug, on ), asks ) ->
                    { w | asks = asks, server = put slug on w.server, words = w.words ++ [ ( slug, on ) ], answers = w.answers ++ [ ( slug, True ) ] }

        Refused n ->
            with (take n w.asks) <|
                \( ( slug, _ ), asks ) -> { w | asks = asks, answers = w.answers ++ [ ( slug, False ) ] }

        Served n ->
            with (take n w.reads) <|
                \( ( at, what ), reads ) -> { w | reads = reads, found = w.found ++ [ ( at, what, w.server ) ] }

        Answered n ->
            with (take n w.answers) <|
                \( ( slug, ok ), answers ) ->
                    if ok then
                        case Pins.answered slug Nothing w.pins of
                            ( pins, Just want ) ->
                                { w | answers = answers, pins = pins, asks = w.asks ++ [ ( slug, want ) ] }

                            ( pins, Nothing ) ->
                                { w | answers = answers, pins = pins }

                    else
                        { w | answers = answers, pins = Pins.refused slug w.pins }

        Word ->
            with (take 0 w.words) <|
                \( ( slug, on ), words ) -> { w | words = words, pins = Pins.hear slug on (Tuple.second (row slug)) w.pins }

        Found n ->
            with (take n w.found) <|
                \( ( at, what, server ), found ) ->
                    { w
                        | found = found
                        , pins =
                            case what of
                                All ->
                                    Pins.came { at = at, found = Set.toList server |> List.map row } w.pins

                                One slug ->
                                    Pins.learn slug { at = at, found = Set.member slug server } (Tuple.second (row slug)) w.pins
                    }


{-| Everything on its way comes, the kinds in an order of the test's.
-}
settle : List Step -> World -> World
settle order w =
    let
        next =
            List.foldl step w order
    in
    if next.asks == [] && next.reads == [] && next.answers == [] && next.words == [] && next.found == [] then
        next

    else
        settle order next


steps : Fuzzer (List Step)
steps =
    let
        some make =
            Fuzz.map make (Fuzz.intRange 0 11)
    in
    Fuzz.listOfLengthBetween 0
        40
        (Fuzz.oneOf
            [ Fuzz.map2 Press (Fuzz.intRange 0 2) Fuzz.bool
            , Fuzz.map2 OtherTab (Fuzz.intRange 0 2) Fuzz.bool
            , Fuzz.constant ReadAll
            , some ReadOne
            , some Done
            , some Refused
            , some Served
            , some Answered
            , Fuzz.constant Word
            , some Found
            ]
        )


orders : Fuzzer (List Step)
orders =
    Fuzz.shuffledList [ Done 1, Served 1, Answered 1, Word, Found 1 ]


shown : World -> List String
shown w =
    Pins.lead w.pins [ { slug = "a" }, { slug = "b" }, { slug = "c" } ] |> List.map .slug |> List.filter (\slug -> Pins.has slug w.pins)


suite : Test
suite =
    describe "Pins, whatever comes first"
        [ fuzz2 steps orders "once all has come, what is pinned here is what is pinned there, each once" <|
            \all order ->
                let
                    end =
                        List.foldl step start all |> settle order
                in
                List.sort (shown end) |> Expect.equal (Set.toList end.server)
        ]
