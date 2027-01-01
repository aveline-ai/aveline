module Ui.Field exposing (Config, Kind(..), Named(..), hints, named, view)

{-| A one-line text field, the shared part (docs/client.md, "Text
fields"). It draws what the box it replaces drew (`look`: that box's own
classes) and carries the rules every text box keeps on a phone, by
construction:

  - 16 px type under 700 wide or under a finger, so iOS does not zoom
    the page on focus, and a 44 px touch target (`.av-field`, the sheet);
  - a name: a label drawn by the caller for its `id`, or an `aria-label`;
  - the keyboard its kind of words needs (`Kind`, `hints`): `inputmode`,
    `enterkeyhint`, `autocapitalize`, `autocorrect`, `autocomplete`,
    `spellcheck`.

`Ui.TextArea` is the same for a box of many lines.

-}

import Html exposing (Attribute, Html)
import Html.Attributes as A
import Html.Events as E


{-| What is written in the box, which decides the keyboard.
-}
type Kind
    = -- prose: sentences, the keyboard's corrections on
      Words
      -- a name or a title: as typed (names here are often lower case),
      -- no corrections
    | Name
      -- a search: the search key, nothing capitalised or corrected
    | Search
    | Email
      -- code, SQL, an address, a slug: exactly what is typed
    | Code
      -- a web or database address
    | Url
      -- digits
    | Number


{-| Where the box's name comes from.
-}
type Named
    = -- a `<label for=id>` the caller draws (seen, or `.av-sr-only`)
      ByLabel
    | Aria String


type alias Config msg =
    { id : String
    , kind : Kind
    , named : Named

    -- the classes of the look it keeps (the box it replaces)
    , look : String
    , value : String
    , onInput : String -> msg

    -- anything else the box needs (a placeholder, a `maxlength`, another
    -- `enterkeyhint`): these come last, so they win over the kind's
    , attrs : List (Attribute msg)
    }


{-| The attributes a kind of words gives its box, as name and value.
-}
hints : Kind -> List ( String, String )
hints kind =
    case kind of
        Words ->
            [ ( "autocapitalize", "sentences" ), ( "spellcheck", "true" ) ]

        Name ->
            [ ( "autocapitalize", "none" ), ( "autocorrect", "off" ), ( "spellcheck", "false" ) ]

        Search ->
            [ ( "inputmode", "search" ), ( "enterkeyhint", "search" ), ( "autocapitalize", "none" ), ( "autocorrect", "off" ), ( "autocomplete", "off" ), ( "spellcheck", "false" ) ]

        Email ->
            [ ( "inputmode", "email" ), ( "autocapitalize", "none" ), ( "autocorrect", "off" ), ( "autocomplete", "email" ), ( "spellcheck", "false" ) ]

        Code ->
            [ ( "autocapitalize", "none" ), ( "autocorrect", "off" ), ( "autocomplete", "off" ), ( "spellcheck", "false" ) ]

        Url ->
            [ ( "inputmode", "url" ), ( "autocapitalize", "none" ), ( "autocorrect", "off" ), ( "autocomplete", "off" ), ( "spellcheck", "false" ) ]

        Number ->
            [ ( "inputmode", "numeric" ), ( "autocapitalize", "none" ), ( "autocorrect", "off" ), ( "autocomplete", "off" ), ( "spellcheck", "false" ) ]


{-| The name's attribute, if the box carries it itself.
-}
named : Named -> List ( String, String )
named by =
    case by of
        ByLabel ->
            []

        Aria words ->
            [ ( "aria-label", words ) ]


view : Config msg -> Html msg
view config =
    Html.input
        (A.id config.id
            :: A.class ("av-field " ++ config.look)
            :: A.type_ "text"
            :: A.value config.value
            :: E.onInput config.onInput
            :: List.map (\( name, value ) -> A.attribute name value) (hints config.kind ++ named config.named)
            ++ config.attrs
        )
        []
