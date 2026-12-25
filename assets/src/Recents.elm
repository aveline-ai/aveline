module Recents exposing (Entry, Hold, Kept, buttons, cap, decode, encode, freed, holdFor, key, known, most, opened, rest, tapped)

{-| The workspaces a person has opened on this device, newest first, and
the ones the phone's bar offers to switch to in one tap (docs/client.md,
"The phone's bar: the other workspaces"). Pure: the list in, the list
out. `Main` keeps it per person in the browser (`Device.keep`, by `key`)
and takes it away when they log out (`Device.forget`).

A workspace is known by its id, so one renamed is the same one and one
made again under an old slug is not.

-}

import Json.Decode as D
import Json.Encode as E


{-| A workspace opened here, and when (milliseconds).
-}
type alias Entry =
    { id : String
    , at : Int
    }


{-| What is kept: newest first, each workspace once, `most` at most.
-}
type alias Kept =
    List Entry


{-| How many buttons the bar has at most.
-}
cap : Int
cap =
    2


{-| How many workspaces are remembered: more than the bar shows, so that
leaving one of the two brings back the one before them.
-}
most : Int
most =
    12


{-| Where a person's list is kept in the browser. An id that is not an
account's id (letters, digits, hyphens; 64 at most) has no key.
-}
key : String -> Maybe String
key readerId =
    if readerId /= "" && String.length readerId <= 64 && String.all (\c -> Char.isAlphaNum c || c == '-') readerId then
        Just ("av-opened-" ++ readerId)

    else
        Nothing


{-| A workspace opened now: it is the newest, once. Its moment is at least
one past the newest kept, so a clock that was once ahead (and left a
moment still to come) does not keep older ones in front of it.
-}
opened : String -> Int -> Kept -> Kept
opened id at kept =
    let
        newest =
            List.map .at kept |> List.maximum |> Maybe.withDefault at
    in
    ({ id = id, at = max at (newest + 1) } :: List.filter (\e -> e.id /= id) kept)
        |> tidy


{-| A double tap is one switch. A tap on a button takes the reader to the
other workspace, where the button under the same thumb now leads back: so
for `holdFor` milliseconds after a tap the buttons take no tap (`held`).
`taps` numbers the taps, so only the last one's timer frees them.
-}
type alias Hold =
    { taps : Int
    , held : Bool
    }


rest : Hold
rest =
    { taps = 0, held = False }


holdFor : Int
holdFor =
    400


{-| A button tapped. At rest: it is taken, and the buttons are held until
this tap's timer (its number is `taps`) says `freed`. Held: Nothing, the
tap is not taken.
-}
tapped : Hold -> Maybe Hold
tapped hold =
    if hold.held then
        Nothing

    else
        Just { taps = hold.taps + 1, held = True }


freed : Int -> Hold -> Hold
freed tap hold =
    if tap == hold.taps then
        { hold | held = False }

    else
        hold


{-| Only the workspaces the person is still in: one they left, or that
is gone, is dropped.
-}
known : List String -> Kept -> Kept
known ids kept =
    List.filter (\e -> List.member e.id ids) kept


{-| The workspaces the bar offers, most recently opened first: opened
here before, still the person's, not the one on screen; `cap` at most.
A person who has opened one workspace only has none.
-}
buttons : { here : String, places : List { a | id : String }, kept : Kept } -> List { a | id : String }
buttons { here, places, kept } =
    tidy kept
        |> List.filter (\e -> e.id /= here)
        |> List.filterMap (\e -> places |> List.filter (\p -> p.id == e.id) |> List.head)
        |> List.take cap


{-| Newest first (the earlier of two at one moment first, as given),
each workspace once, `most` at most.
-}
tidy : Kept -> Kept
tidy kept =
    kept
        |> List.sortBy (\e -> negate e.at)
        |> List.foldl
            (\e seen ->
                if List.any (\s -> s.id == e.id) seen then
                    seen

                else
                    seen ++ [ e ]
            )
            []
        |> List.take most


encode : Kept -> String
encode kept =
    E.encode 0 (E.list (\e -> E.object [ ( "id", E.string e.id ), ( "at", E.int e.at ) ]) (tidy kept))


{-| What the browser kept, read leniently: anything that is not a list is
nothing, and an entry that is not `{id, at}` is left out.
-}
decode : String -> Kept
decode raw =
    let
        entry =
            D.oneOf
                [ D.map2 (\id at -> Just { id = id, at = at }) (D.field "id" D.string) (D.field "at" D.int)
                , D.succeed Nothing
                ]
    in
    D.decodeString (D.list entry) raw
        |> Result.map (List.filterMap identity >> List.filter (\e -> e.id /= "" && String.length e.id <= 64) >> tidy)
        |> Result.withDefault []
