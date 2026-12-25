module Ui.Person exposing (Faces, Known, Shown, Size(..), hovers, hue, initial, spoken, still, view)

{-| A person, wherever one is shown (the chat, the thread list, the `@`
picker, their card, Team, the bell, a doc's history, the bar, the account
menu, the drawer): a small rounded
square holding their photo, else the first letter of their name now on a
colour of their own. (An agent keeps its own mark, a round one: it is not
a person.)

The box is one fixed size whatever is in it. Under a photo it is a plain
tile with the letter there unseen; a photo that fails to load gives way to
the letter on its colour (`data-lost`, set by `assets/js/photo/photo.js`),
and nothing moves in either case. Each photo is an
image of its own (keyed by its address): one image given another address
would go on showing the last person's face until the next had loaded. A screen reader passes over it: the
name stands beside it, or names the group it is in.

**It behaves the same everywhere, and a place that shows one says only who
and how large.** With a mouse, resting on it opens their card
(`Workspace.PersonHover`); a press is the row's or the button's it stands
in. No place has a person's `<img>`, hover or card of its own
(`test/aveline_web/person_component_test.exs` holds them to it).

-}

import Html exposing (Html)
import Html.Attributes exposing (alt, attribute, class, classList, height, src, width)
import Html.Keyed as Keyed


{-| Who, where their photo is read (Nothing: they have none, or are no
longer in the workspace), and whether they are online: then a green dot
stands at the picture's lower right corner, cut out of it, so that it reads
on any photo and whatever is behind. Away, nothing does.
-}
type alias Shown =
    { id : String
    , name : String
    , src : Maybe String
    , online : Bool
    }


{-| Someone as a place has them: their name and photo as it read them, which
the page may know better by now.
-}
type alias Known =
    { id : String
    , name : String
    , photo : Maybe Int
    }


{-| What the page knows of everyone (`Workspace.Page.faces`): the one thing a
place that shows people is given.
-}
type alias Faces =
    Known -> Shown


{-| By its side in pixels: 18 in the thread list, 20 in the `@` picker, 24
in the chat and the bar, 32 in Team's list, 34 in the bell, 40 in the account
menu, 96 on a member's page. `Large` fills a person's card,
which says in words whether they are online.
-}
type Size
    = S18
    | S20
    | S24
    | S32
    | S34
    | S40
    | S96
    | Large


view : Size -> Shown -> Html msg
view size person =
    draw (hovers person) size person


{-| The same, that opens no card: the reader's own beside their menu, and the
large one on the card itself.
-}
still : Size -> Shown -> Html msg
still =
    draw []


{-| What opens someone's card under a mouse: on their picture always, and on
their name where that stands for them (at the head of their messages, an
`@name`).
-}
hovers : { a | id : String, name : String } -> List (Html.Attribute msg)
hovers person =
    [ attribute "data-hovers" person.id, attribute "data-hovers-name" person.name ]


{-| What the dot says to who cannot see it: beside someone's name, once.
-}
spoken : Shown -> Html msg
spoken person =
    if person.online then
        Html.span [ class "av-sr-only" ] [ Html.text ", online" ]

    else
        Html.text ""


draw : List (Html.Attribute msg) -> Size -> Shown -> Html msg
draw more size person =
    let
        px =
            side size

        letter =
            ( "letter", Html.text (initial person.name) )

        dotted =
            person.online && size /= Large

        dot =
            if dotted then
                [ ( "dot", Html.span [ class "av-av-dot" ] [] ) ]

            else
                []

        box kind =
            Keyed.node "span"
                (class ("av-av is-person is-hue-" ++ String.fromInt (hue person.id) ++ " is-" ++ String.fromInt px ++ kind)
                    :: classList [ ( "is-online", dotted ) ]
                    :: attribute "data-person" person.id
                    :: attribute "aria-hidden" "true"
                    :: more
                )
    in
    case person.src of
        Just url ->
            box " has-photo"
                (letter
                    :: ( url, Html.img [ src url, alt "", width px, height px, class "av-av-photo", attribute "data-photo" "" ] [] )
                    :: dot
                )

        Nothing ->
            box "" (letter :: dot)


side : Size -> Int
side size =
    case size of
        S18 ->
            18

        S20 ->
            20

        S24 ->
            24

        S32 ->
            32

        S34 ->
            34

        S40 ->
            40

        S96 ->
            96

        Large ->
            240


{-| The letter: the first of the name, in capitals. The first character
whole, as a reader sees it: an emoji of several code points (a flag, a
skin tone, a joined family, a keycap) or a letter with its accents is one,
never half of one. A capital that would be longer ("ß" is "SS") is not
taken: the letter stays as written.
-}
initial : String -> String
initial name =
    let
        first =
            grapheme (String.trim name)

        upper =
            String.toUpper first
    in
    if String.length upper == String.length first then
        upper

    else
        first


{-| The first character with all that belongs to it: a pair of regional
indicators (a flag), and after any other, the marks, selectors, skin
tones and tags that follow, and whatever a joiner ties on.
-}
grapheme : String -> String
grapheme text =
    case String.uncons text of
        Nothing ->
            ""

        Just ( first, rest ) ->
            if regional first then
                case String.uncons rest of
                    Just ( second, _ ) ->
                        if regional second then
                            String.fromList [ first, second ]

                        else
                            String.fromChar first

                    Nothing ->
                        String.fromChar first

            else
                String.cons first (trail rest)


trail : String -> String
trail text =
    case String.uncons text of
        Just ( c, rest ) ->
            if Char.toCode c == 0x200D then
                -- A joiner and what it joins; one with nothing after it is
                -- left out.
                case String.uncons rest of
                    Just ( joined, after ) ->
                        String.fromList [ c, joined ] ++ trail after

                    Nothing ->
                        ""

            else if extends c then
                String.cons c (trail rest)

            else
                ""

        Nothing ->
            ""


regional : Char -> Bool
regional c =
    within 0x0001F1E6 0x0001F1FF (Char.toCode c)


{-| What only ever follows: combining marks, variation selectors, the
keycap, skin tones, tags.
-}
extends : Char -> Bool
extends c =
    let
        code =
            Char.toCode c
    in
    List.any (\( low, high ) -> within low high code)
        [ ( 0x0300, 0x036F )
        , ( 0x1AB0, 0x1AFF )
        , ( 0x1DC0, 0x1DFF )
        , ( 0x20D0, 0x20FF )
        , ( 0xFE00, 0xFE0F )
        , ( 0xFE20, 0xFE2F )
        , ( 0x0001F3FB, 0x0001F3FF )
        , ( 0x000E0020, 0x000E007F )
        ]


within : Int -> Int -> Int -> Bool
within low high code =
    code >= low && code <= high


{-| One of the six colours, 0 to 5, by the account's id alone: the same in
every workspace, whoever comes or goes, and whatever they are called now.
-}
hue : String -> Int
hue id =
    String.foldl (\c acc -> modBy 1000003 (acc * 31 + Char.toCode c)) 7 id |> modBy 6
