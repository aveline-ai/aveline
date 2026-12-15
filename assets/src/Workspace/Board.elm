module Workspace.Board exposing
    ( Board
    , Card
    , Column
    , Desk
    , Hand(..)
    , Move
    , Place
    , Rules
    , Said
    , Sign(..)
    , add
    , columnOf
    , confirm
    , desk
    , fail
    , held
    , hold
    , leaves
    , menuPlace
    , pageFrom
    , paged
    , place
    , queue
    , renewed
    , sendable
    , shown
    , signDecoder
    , tagsAfter
    , words
    )

{-| Pure: data in, data out. A docs board and the moves made on it
(docs/client.md, "Moving a card"): which tags a move leaves a doc with,
where its card lands, what the hand on it does (pressed, lifted, over a
column, dropped, put back), and the moves the server has not answered.

The board kept is the server's; what is drawn is that with the moves not
answered yet made on it (`shown`), so one that is refused is simply left
out, and everything stands where it stood.

-}

import Json.Decode as D
import Set exposing (Set)
import Workspace.TagFilter as TagFilter


type alias Card =
    { slug : String, title : String, tags : List String, by : String }


type alias Column =
    { tag : String, count : Int, docs : List Card, more : Maybe String }


{-| A board: its columns (at most 50 tags, then none) and how many tags
its scope has in all.
-}
type alias Board =
    { slug : String, columns : List Column, inScope : Int }


{-| What the board's view says of it: the scope it groups by, its order
("recent", "oldest" or "title"), and the tags it asks for.
-}
type alias Rules =
    { scope : String, sort : String, own : List String }


{-| A card to another column (a column is its tag, or "none"). `sent`: the
server has been asked. `byMenu`: the focus goes with it. `board` is where
it was made; another board of its scope shows it too.
-}
type alias Move =
    { board : String, scope : String, card : Card, from : String, to : String, sent : Bool, byMenu : Bool }


{-| What the hand does with a card: nothing, pressed (it may be a click,
or a scroll), or lifted, over a column or none.
-}
type Hand
    = Still
    | Pressed String
    | Held String (Maybe String)


{-| What `<av-board>` says of the hand.
-}
type Sign
    = Press String
    | Lift
    | Over (Maybe String)
    | Drop
    | Cancel


{-| The line about the last move: about which doc, in words. `loud` is
shown; every one is read aloud.
-}
type alias Said =
    { slug : String, title : String, words : String, loud : Bool }


{-| Everything going on at a board. `landed`: the cards put somewhere here
since the server last said what is there. `stale`: it is to be asked
again once nothing is in the hand, open or unanswered; `asking`, it is.
`turn` counts the answers, so a board asked for before one is known to be older.
-}
type alias Desk =
    { hand : Hand, moves : List Move, landed : Set String, said : Maybe Said, stale : Bool, asking : Bool, turn : Int }


desk : Desk
desk =
    { hand = Still, moves = [], landed = Set.empty, said = Nothing, stale = False, asking = False, turn = 0 }



-- A MOVE


{-| A doc's tags once its tag of the board's scope is the column's: in the
old one's place, at the end from none, gone for none. The others stay.
-}
tagsAfter : String -> String -> List String -> List String
tagsAfter scope to tags =
    let
        its t =
            TagFilter.scope t == Just scope
    in
    if to == "none" then
        List.filter (its >> not) tags

    else if List.any its tags then
        List.map
            (\t ->
                if its t then
                    to

                else
                    t
            )
            tags

    else
        tags ++ [ to ]


{-| Whether a doc put in this column is no longer in the view: the view
asks for tags of the scope, and this is none of them.
-}
leaves : Rules -> String -> Bool
leaves rules to =
    case List.filter (\t -> TagFilter.scope t == Just rules.scope) rules.own of
        [] ->
            False

        asked ->
            not (List.member to asked)


columnOf : String -> Board -> Maybe Column
columnOf slug board =
    List.filter (\c -> List.any (\d -> d.slug == slug) c.docs) board.columns |> List.head


{-| A column's cards with one more where the view's order puts it: newest
change first, on top; oldest first, at the bottom; by title, among the
titles. At the bottom is after the last card here: with more of the column
to ask for it belongs further down, and goes there once they are.
-}
add : Rules -> Card -> List Card -> List Card
add rules card cards =
    let
        key c =
            ( String.toLower c.title, c.slug )

        ( before, after ) =
            if rules.sort == "title" then
                List.partition (\c -> key c < key card) cards

            else if rules.sort == "oldest" then
                ( cards, [] )

            else
                ( [], cards )
    in
    before ++ card :: after


{-| The move made on a board, its counts with it. Nothing when the card is
there already, so a board the server said after the move is the same; nor
on another view's board that does not have the card.
-}
place : Rules -> Move -> Board -> Board
place rules move board =
    let
        found =
            columnOf move.card.slug board |> Maybe.map .tag

        from =
            Maybe.withDefault move.from found

        card =
            move.card

        there =
            { card | tags = tagsAfter rules.scope move.to card.tags }

        each c =
            if c.tag == from then
                { c | count = max 0 (c.count - 1), docs = List.filter (\d -> d.slug /= card.slug) c.docs }

            else if c.tag == move.to && not (leaves rules move.to) then
                { c | count = c.count + 1, docs = add rules there c.docs }

            else
                c
    in
    if rules.scope /= move.scope || from == move.to || (found == Nothing && board.slug /= move.board) then
        board

    else
        { board | columns = List.map each board.columns }


{-| The board as it is drawn: the server's, with the moves it has not
answered.
-}
shown : Rules -> Desk -> Board -> Board
shown rules d board =
    List.foldl (place rules) board d.moves



-- THE HAND


{-| The card in the hand, and the column under it.
-}
held : Hand -> Maybe ( String, Maybe String )
held hand =
    case hand of
        Held slug over ->
            Just ( slug, over )

        Pressed _ ->
            Nothing

        Still ->
            Nothing


{-| The hand after a sign, and the card and column of a drop that moves
it. `board` is the one drawn. Only a press lifts; a drop outside every
column, or where the card was, puts it back.
-}
hold : Board -> Sign -> Hand -> ( Hand, Maybe ( String, String ) )
hold board sign hand =
    case ( sign, hand ) of
        ( Press slug, _ ) ->
            ( if columnOf slug board == Nothing then
                Still

              else
                Pressed slug
            , Nothing
            )

        ( Lift, Pressed slug ) ->
            ( Held slug Nothing, Nothing )

        ( Lift, _ ) ->
            ( hand, Nothing )

        ( Over to, Held slug _ ) ->
            ( Held slug (to |> Maybe.andThen (\t -> List.filter (\c -> c.tag == t) board.columns |> List.head) |> Maybe.map .tag), Nothing )

        ( Over _, _ ) ->
            ( hand, Nothing )

        ( Drop, Held slug (Just to) ) ->
            ( Still
            , case columnOf slug board of
                Just from ->
                    if from.tag == to then
                        Nothing

                    else
                        Just ( slug, to )

                Nothing ->
                    Nothing
            )

        ( Drop, _ ) ->
            ( Still, Nothing )

        ( Cancel, _ ) ->
            ( Still, Nothing )


signDecoder : D.Decoder Sign
signDecoder =
    D.field "is" D.string
        |> D.andThen
            (\is ->
                case is of
                    "press" ->
                        D.map Press (D.field "card" D.string)

                    "lift" ->
                        D.succeed Lift

                    "over" ->
                        D.map Over (D.field "column" (D.nullable D.string))

                    "drop" ->
                        D.succeed Drop

                    "cancel" ->
                        D.succeed Cancel

                    _ ->
                        D.fail "no such sign"
            )



-- THE MOVES NOT ANSWERED


{-| A card asked to another column, from the board drawn: after the others.
A card has one move at the server at a time, so each goes from where the
last left it; one still waiting its turn goes straight to the new column
(or not at all, when that is where it is).
-}
queue : Rules -> Bool -> Board -> String -> String -> Desk -> Desk
queue rules byMenu board slug to d =
    case columnOf slug board of
        Nothing ->
            d

        Just from ->
            case List.filter (\c -> c.slug == slug) from.docs |> List.head of
                Just card ->
                    if from.tag == to || not (List.any (\c -> c.tag == to) board.columns) then
                        d

                    else
                        { d
                            | moves = queued { board = board.slug, scope = rules.scope, card = card, from = from.tag, to = to, sent = False, byMenu = byMenu } d.moves
                            , landed = Set.insert slug d.landed
                            , said = Just (moved rules card from.tag to)
                        }

                Nothing ->
                    d


queued : Move -> List Move -> List Move
queued move moves =
    case List.partition (\m -> m.card.slug == move.card.slug && m.scope == move.scope && not m.sent) moves of
        ( waiting :: _, others ) ->
            if waiting.from == move.to then
                others

            else
                others ++ [ { waiting | board = move.board, to = move.to, byMenu = move.byMenu } ]

        ( [], _ ) ->
            moves ++ [ move ]


{-| The moves to ask the server for now (a card's first, when none of its
is there already), and the moves with those marked.
-}
sendable : List Move -> ( List Move, List Move )
sendable moves =
    let
        step m ( ( busy, now ), all ) =
            if m.sent || Set.member m.card.slug busy then
                ( ( Set.insert m.card.slug busy, now ), m :: all )

            else
                ( ( Set.insert m.card.slug busy, { m | sent = True } :: now ), { m | sent = True } :: all )

        ( ( _, send ), marked ) =
            List.foldl step ( ( Set.empty, [] ), [] ) moves
    in
    ( List.reverse send, List.reverse marked )


first : String -> Desk -> ( Maybe Move, List Move )
first slug d =
    case List.partition (\m -> m.card.slug == slug && m.sent) d.moves of
        ( m :: _, rest ) ->
            ( Just m, rest )

        ( [], rest ) ->
            ( Nothing, rest )


{-| The server made a card's move: it is the board's own now, the card as
the server says it. Another view's board by now has it where it shows the
card, and is asked for again.
-}
confirm : Rules -> Card -> Maybe Board -> Desk -> ( Maybe Board, Desk )
confirm rules card board d =
    let
        ( done, rest ) =
            first card.slug d

        told c =
            { c
                | docs =
                    List.map
                        (\x ->
                            if x.slug == card.slug then
                                card

                            else
                                x
                        )
                        c.docs
            }

        next =
            { d | moves = rest, turn = d.turn + 1 }
    in
    case ( done, board ) of
        ( Just move, Just b ) ->
            if b.slug == move.board then
                ( Just (place rules move b |> (\p -> { p | columns = List.map told p.columns })), next )

            else
                ( Just (place rules move b), { next | stale = True } )

        _ ->
            ( board, next )


{-| The server did not make a card's move: it and the card's later ones
of the scope are dropped, so the card is back where it was, the line says why, and the
board is asked for again. Answers whether the focus goes back with it.
-}
fail : String -> String -> Desk -> ( Bool, Desk )
fail slug why d =
    case first slug d of
        ( Just move, rest ) ->
            ( move.byMenu
            , { d
                | moves = List.filter (\m -> m.card.slug /= slug || m.scope /= move.scope) rest
                , landed = Set.remove slug d.landed
                , said = Just { slug = slug, title = move.card.title, words = "was not moved. " ++ why, loud = True }
                , stale = True
                , turn = d.turn + 1
              }
            )

        ( Nothing, _ ) ->
            ( False, d )


moved : Rules -> Card -> String -> String -> Said
moved rules card from to =
    let
        now =
            if to == "none" then
                "has no " ++ rules.scope ++ " tag now"

            else
                "is " ++ to ++ " now"
    in
    if leaves rules to then
        { slug = card.slug, title = card.title, words = now ++ ", so it left this view.", loud = True }

    else
        { slug = card.slug
        , title = card.title
        , words =
            if to == "none" then
                "was taken out of " ++ from ++ "."

            else
                "was moved to " ++ to ++ "."
        , loud = False
        }


{-| What is said of the column a card would be dropped in.
-}
words : Rules -> String -> String
words rules tag =
    if leaves rules tag then
        tag ++ ", not in this view"

    else
        tag



-- PAGES, AND THE BOARD AGAIN


{-| Where a column's next page is asked from: after the cards here, less
those put here, or on their way out, since the server said so (they may
not be counted there, or are further down). What comes twice is dropped.
-}
pageFrom : Desk -> Column -> Int
pageFrom d column =
    let
        unsure =
            List.foldl (.card >> .slug >> Set.insert) d.landed d.moves
    in
    List.length (List.filter (\c -> not (Set.member c.slug unsure)) column.docs)


{-| A column with its next page: a card that comes again goes where the
page has it.
-}
paged : String -> ( List Card, Maybe String ) -> Board -> Board
paged tag ( cards, more ) board =
    let
        again =
            Set.fromList (List.map .slug cards)

        each c =
            if c.tag == tag then
                { c | docs = List.filter (\d -> not (Set.member d.slug again)) c.docs ++ cards, more = more }

            else
                c
    in
    { board | columns = List.map each board.columns }


{-| The board the server says now, in place of the one here. A column that
had more pages keeps those, less what is elsewhere now, unless they no
longer add up.
-}
renewed : Board -> Board -> Board
renewed old new =
    let
        known =
            List.concatMap (.docs >> List.map .slug) new.columns |> Set.fromList

        each c =
            let
                kept =
                    List.filter (\o -> o.tag == c.tag) old.columns
                        |> List.concatMap .docs
                        |> List.drop (List.length c.docs)
                        |> List.filter (\d -> not (Set.member d.slug known))

                docs =
                    c.docs ++ kept
            in
            if c.more == Nothing || List.length docs > c.count then
                c

            else if List.length docs == c.count then
                { c | docs = docs, more = Nothing }

            else
                { c | docs = docs }
    in
    { new | columns = List.map each new.columns }



-- THE MENU'S PLACE


{-| Where a card's Move to menu hangs: under its button, or over it when
there is more room there; inside the screen.
-}
type alias Place =
    { left : Float, top : Maybe Float, bottom : Maybe Float, height : Float }


menuPlace : { x : Float, y : Float, width : Float, height : Float } -> { width : Float, height : Float } -> Int -> Place
menuPlace button screen rows =
    let
        wide =
            240

        -- Its rows at a finger's height, and the label over them.
        tall =
            toFloat rows * 44 + 48

        under =
            screen.height - button.y - button.height - 12

        over =
            button.y - 12

        left =
            clamp 8 (max 8 (screen.width - wide - 8)) (button.x + button.width - wide)
    in
    if under >= min tall 320 || under >= over then
        { left = left, top = Just (button.y + button.height + 4), bottom = Nothing, height = under }

    else
        { left = left, top = Nothing, bottom = Just (screen.height - button.y + 4), height = over }
