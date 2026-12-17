module Workspace.PersonHover exposing (Model, Said(..), Spot, Target, Wait, decoder, due, heard, init, shown, times)

{-| When a person's card opens and closes under a mouse (docs/client.md, "A
person's card"): pure, and the only rules of it. The pointer is followed by
`assets/js/person/hover.js`, for every picture and name `Ui.Person` marks,
wherever it stands; a finger is never said at all.

Resting on someone opens their card; a pointer only passing does not. Off
them, the card waits a moment, long enough to travel into it or back.
Coming to rest on someone else on the way swaps it, sooner than a first
one opens. A scroll, a key or a press (`Gone`) puts it away at once.

A wait is told by its turn: one that ends after something else was heard
does nothing.

-}

import Json.Decode as D exposing (Decoder)


{-| Whom the pointer is on, and where they are on the screen: their picture
or name (`x`, `y`, `w`, `h`), the row it stands in (`left` to `right`), the
window, and how far down it the card may reach: where the composer begins,
else its foot.
-}
type alias Target =
    { id : String
    , name : String
    , spot : Spot
    }


type alias Spot =
    { x : Float, y : Float, w : Float, h : Float, left : Float, right : Float, vw : Float, vh : Float, floor : Float }


type Said
    = Over Target
    | OnCard
    | Off
    | Gone


type Model
    = Model Int At


type At
    = Away
    | Resting Target
    | Open Target Doing


type Doing
    = Held
    | Leaving
    | Swapping Target


{-| In `after` milliseconds, `due turn`.
-}
type alias Wait =
    { after : Float, turn : Int }


{-| Milliseconds: to rest before a card opens, to rest on another while one
is open, and that a card left waits.
-}
times : { rest : Float, swap : Float, grace : Float }
times =
    { rest = 400, swap = 150, grace = 300 }


init : Model
init =
    Model 0 Away


shown : Model -> Maybe Target
shown (Model _ at) =
    case at of
        Open on _ ->
            Just on

        _ ->
            Nothing


same : Target -> Target -> Bool
same a b =
    a.id == b.id && a.spot.x == b.spot.x && a.spot.y == b.spot.y


heard : Said -> Model -> ( Model, Maybe Wait )
heard said ((Model turn at) as model) =
    let
        to next =
            ( Model (turn + 1) next, Nothing )

        wait after next =
            ( Model (turn + 1) next, Just { after = after, turn = turn + 1 } )

        still =
            ( model, Nothing )
    in
    case ( said, at ) of
        ( Gone, Away ) ->
            still

        ( Gone, _ ) ->
            to Away

        ( Over who, Away ) ->
            wait times.rest (Resting who)

        ( Over who, Resting on ) ->
            if same who on then
                still

            else
                wait times.rest (Resting who)

        ( Over who, Open on doing ) ->
            if same who on then
                to (Open on Held)

            else if doing == Swapping who then
                still

            else
                wait times.swap (Open on (Swapping who))

        ( OnCard, Open on _ ) ->
            to (Open on Held)

        ( Off, Open _ Leaving ) ->
            still

        ( Off, Open on _ ) ->
            wait times.grace (Open on Leaving)

        ( _, Resting _ ) ->
            to Away

        ( _, Away ) ->
            still


{-| A wait is over.
-}
due : Int -> Model -> Model
due ended ((Model turn at) as model) =
    if ended /= turn then
        model

    else
        case at of
            Resting on ->
                Model turn (Open on Held)

            Open _ Leaving ->
                Model turn Away

            Open _ (Swapping who) ->
                Model turn (Open who Held)

            _ ->
                model


{-| What `hover.js` says.
-}
decoder : Decoder Said
decoder =
    D.field "on" D.string
        |> D.andThen
            (\on ->
                case on of
                    "person" ->
                        D.map3 (\id name spot -> Over { id = id, name = name, spot = spot })
                            (D.field "id" D.string)
                            (D.field "name" D.string)
                            (D.field "spot" spotDecoder)

                    "card" ->
                        D.succeed OnCard

                    "nobody" ->
                        D.succeed Off

                    "gone" ->
                        D.succeed Gone

                    other ->
                        D.fail ("unknown " ++ other)
            )


spotDecoder : Decoder Spot
spotDecoder =
    D.map8 (\x y w h left right vw vh -> Spot x y w h left right vw vh)
        (D.field "x" D.float)
        (D.field "y" D.float)
        (D.field "w" D.float)
        (D.field "h" D.float)
        (D.field "left" D.float)
        (D.field "right" D.float)
        (D.field "vw" D.float)
        (D.field "vh" D.float)
        |> D.andThen (\spot -> D.map spot (D.field "floor" D.float))
