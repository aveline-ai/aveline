port module Photo exposing (At(..), Model, Msg(..), Out(..), ask, close, init, isBusy, isFraming, isOpen, pick, subscriptions, update, view)

{-| The reader's own photo, from the account menu: "Add a photo" opens the
file chooser at once, and the picture chosen opens in a dialog to be framed
(`Photo.Crop`, the pure part) and saved; "Remove photo" asks once and
removes it. One photo for the account, the same in every workspace.

The browser's half (the chooser, opening the picture, drawing the square as
the JPEG that is sent) is `assets/js/photo/photo.js`; a picture it will not
open is refused in the same dialog. What a photo is, is the server's to
decide (`Aveline.Photos`).

-}

import Api
import File exposing (File)
import Html exposing (Html)
import Html.Attributes as A exposing (attribute, class, classList, id)
import Html.Events as E
import Json.Decode as D
import Json.Encode as Enc
import Photo.Crop as Crop exposing (Crop)
import Session exposing (Session)
import Ui.Dialog as Dialog
import Ui.Person as Person
import Workspace.Config exposing (Asked)
import Workspace.Icon as Icon


port photoDo : Enc.Value -> Cmd msg


port photoIn : (D.Value -> msg) -> Sub msg


{-| `sent`: how many changes were sent, so the answer to one whose dialog is
closed still counts (the photo did change) and never moves the dialog open
by then; `done`: the newest of them answered.
-}
type alias Model =
    { dialog : Maybe Dialog
    , sent : Int
    , done : Int
    }


{-| `busy`: a save (or a removal) on its way, the how-manieth once it is sent;
`error`: why the last one was not done.
-}
type alias Dialog =
    { at : At
    , busy : Maybe Int
    , error : Maybe String
    }


type At
    = Opening
    | Refused String Int
    | Framing Framed
    | Removing


{-| `keys`: the picture has the focus, so the arrows are its own.
-}
type alias Framed =
    { url : String, crop : Crop, hands : Crop.Hands, keys : Bool }


type Msg
    = Heard D.Value
    | PickAgain
    | Pressed Int Crop.Point
    | Dragged Int Crop.Point
    | Lifted Int
    | Wheeled Float Crop.Point
    | Zoomed Float
    | Keyed Crop.Press
    | Focused Bool
    | Save
    | Remove
    | Close
    | Done Int Asked (Result Api.Error (Maybe Int))


{-| `Changed`: the photo is this now (Nothing: none), as of when it was asked;
`Closed`: the dialog is gone, and the focus goes back to what opened it.
-}
type Out
    = NoOut
    | Changed Asked (Maybe Int)
    | Closed


init : Model
init =
    { dialog = Nothing, sent = 0, done = 0 }


isOpen : Model -> Bool
isOpen model =
    model.dialog /= Nothing


{-| Whether a save (or a removal) is on its way.
-}
isBusy : Model -> Bool
isBusy model =
    Maybe.andThen .busy model.dialog /= Nothing


{-| Whether there is a picture in it to frame.
-}
isFraming : Model -> Bool
isFraming model =
    case Maybe.map .at model.dialog of
        Just (Framing _) ->
            True

        _ ->
            False


{-| Choose a file. The dialog opens when one is chosen, not before.
-}
pick : Cmd msg
pick =
    photoDo (Enc.object [ ( "do", Enc.string "pick" ) ])


{-| "Remove photo": asked once.
-}
ask : Model -> Model
ask model =
    { model | dialog = Just { at = Removing, busy = Nothing, error = Nothing } }


{-| The dialog put away; the picture open in the browser is let go.
-}
close : Model -> ( Model, Cmd msg )
close model =
    ( { model | dialog = Nothing }
    , if isOpen model then
        photoDo (Enc.object [ ( "do", Enc.string "drop" ) ])

      else
        Cmd.none
    )


subscriptions : Sub Msg
subscriptions =
    photoIn Heard


{-| `asked`: what a change sent now is known by (`Workspace.Page.photoAsk`).
-}
update : { session : Session, asked : Asked } -> Msg -> Model -> ( Model, Cmd Msg, Out )
update ctx msg model =
    let
        stay =
            ( model, Cmd.none, NoOut )

        with dialog =
            { model | dialog = Just dialog }

        send request dialog =
            let
                n =
                    model.sent + 1
            in
            ( { model | dialog = Just { dialog | busy = Just n, error = Nothing }, sent = n }
            , request (Done n ctx.asked)
            , NoOut
            )
    in
    case ( msg, model.dialog ) of
        ( Heard value, _ ) ->
            case ( D.decodeValue lineDecoder value, model.dialog ) of
                ( Ok LineOpening, _ ) ->
                    ( with { at = Opening, busy = Nothing, error = Nothing }, Cmd.none, NoOut )

                ( Ok (LineOpened url width height), Just _ ) ->
                    ( with { at = Framing { url = url, crop = Crop.start width height, hands = Crop.free, keys = False }, busy = Nothing, error = Nothing }
                    , Cmd.none
                    , NoOut
                    )

                ( Ok (LineRefused why bytes), Just _ ) ->
                    ( with { at = Refused why bytes, busy = Nothing, error = Nothing }, Cmd.none, NoOut )

                ( Ok (LineCut file), Just dialog ) ->
                    send (Api.postFile ctx.session "/papi/me/photo" file photoDecoder) dialog

                ( Ok LineUncut, Just dialog ) ->
                    ( with { dialog | busy = Nothing, error = Just notSaved }, Cmd.none, NoOut )

                _ ->
                    stay

        ( Done n asked result, _ ) ->
            let
                mine =
                    model.dialog |> Maybe.andThen .busy |> (==) (Just n)
            in
            case ( result, model.dialog ) of
                ( Ok photo, _ ) ->
                    let
                        ( next, cmd ) =
                            if mine then
                                close model

                            else
                                ( model, Cmd.none )
                    in
                    ( { next | done = max n model.done }
                    , cmd
                    , if n > model.done then
                        Changed asked photo

                      else
                        NoOut
                    )

                ( Err e, Just dialog ) ->
                    if mine then
                        ( with { dialog | busy = Nothing, error = Just (failure dialog.at e) }, Cmd.none, NoOut )

                    else
                        stay

                ( Err _, Nothing ) ->
                    stay

        ( Close, Just _ ) ->
            close model |> (\( next, cmd ) -> ( next, cmd, Closed ))

        ( PickAgain, Just _ ) ->
            ( model, pick, NoOut )

        ( Remove, Just dialog ) ->
            if dialog.busy == Nothing then
                send (Api.delete ctx.session "/papi/me/photo" photoDecoder) dialog

            else
                stay

        ( Save, Just dialog ) ->
            case ( dialog.busy, dialog.at ) of
                ( Nothing, Framing it ) ->
                    -- Not sent yet: the square is being drawn (`LineCut`).
                    ( with { dialog | busy = Just 0, error = Nothing }, photoDo (cut it.crop), NoOut )

                _ ->
                    stay

        ( _, Just dialog ) ->
            case ( dialog.busy, dialog.at ) of
                -- What is being saved is not moved under it.
                ( Nothing, Framing it ) ->
                    ( with { dialog | at = Framing (framed msg it) }, Cmd.none, NoOut )

                _ ->
                    stay

        ( _, Nothing ) ->
            stay


cut : Crop -> Enc.Value
cut crop =
    Enc.object (( "do", Enc.string "cut" ) :: Crop.encode crop)


framed : Msg -> Framed -> Framed
framed msg it =
    case msg of
        Pressed pointer at ->
            { it | hands = Crop.press pointer at it.hands }

        Dragged pointer at ->
            let
                ( hands, crop ) =
                    Crop.drag pointer at ( it.hands, it.crop )
            in
            { it | hands = hands, crop = crop }

        Lifted pointer ->
            { it | hands = Crop.lift pointer it.hands }

        Wheeled by at ->
            { it | crop = Crop.zoomTo (Crop.zoom it.crop * e ^ (-by / 400)) at it.crop }

        Zoomed z ->
            { it | crop = Crop.zoomTo z { x = 0.5, y = 0.5 } it.crop }

        Keyed press ->
            { it | crop = Crop.key press it.crop |> Maybe.withDefault it.crop }

        Focused on ->
            { it | keys = on }

        _ ->
            it


{-| What the browser's half says.
-}
type Line
    = LineOpening
    | LineOpened String Float Float
    | LineRefused String Int
    | LineCut File
    | LineUncut


lineDecoder : D.Decoder Line
lineDecoder =
    D.field "kind" D.string
        |> D.andThen
            (\kind ->
                case kind of
                    "opening" ->
                        D.succeed LineOpening

                    "opened" ->
                        D.map3 LineOpened (D.field "url" D.string) (D.field "width" D.float) (D.field "height" D.float)

                    "refused" ->
                        D.map2 LineRefused (D.field "why" D.string) (D.field "bytes" D.int)

                    "cut" ->
                        D.map LineCut (D.field "file" File.decoder)

                    "uncut" ->
                        D.succeed LineUncut

                    _ ->
                        D.fail kind
            )


photoDecoder : D.Decoder (Maybe Int)
photoDecoder =
    D.field "photo" (D.nullable D.int)


notSaved : String
notSaved =
    "Couldn't save your photo. Try again."


{-| Why it was not done: the server's own sentence for what will pass with
time (a 429), else that it was not, and to try again.
-}
failure : At -> Api.Error -> String
failure at error =
    case ( Api.errorCode error, at ) of
        ( "rate_limited", _ ) ->
            Api.errorMessage error

        ( "images_unavailable", _ ) ->
            Api.errorMessage error

        ( "signed_out", _ ) ->
            Api.errorMessage error

        ( _, Removing ) ->
            "Couldn't remove your photo. Try again."

        _ ->
            notSaved


{-| The dialog, over the page. `me` is the reader as `Ui.Person` shows them;
`role` the chip beside their name in the workspace on screen, if one is.
-}
view : { me : Person.Shown, role : Maybe String } -> Model -> Html Msg
view ctx model =
    case model.dialog of
        Just dialog ->
            sheet ctx dialog

        Nothing ->
            Html.text ""


sheet : { me : Person.Shown, role : Maybe String } -> Dialog -> Html Msg
sheet ctx model =
    Dialog.view
        { id = "photo-dialog"
        , closeId = "photo-close"
        , label =
            if model.at == Removing then
                "Remove your photo?"

            else
                "Your photo"
        , heading =
            if model.at == Removing then
                "Remove your photo?"

            else
                "Your photo"
        , onClose = Close
        }
        (case model.at of
            Opening ->
                blank { id_ = "photo-opening", title = "Opening your picture", note = "", icon = "photo" }
                    ++ [ foot model { no = "Cancel", yes = "Save", does = Save, ready = False } ]

            Refused why bytes ->
                let
                    ( title, note ) =
                        refusal why bytes
                in
                blank { id_ = "photo-refused", title = title, note = note, icon = "exclamation-triangle" }
                    ++ [ foot model { no = "Cancel", yes = "Choose another", does = PickAgain, ready = True } ]

            Framing it ->
                [ stage it
                , slider (model.busy /= Nothing) it.crop
                , look ctx it
                , line model it.keys
                , foot model { no = "Cancel", yes = "Save", does = Save, ready = True }
                ]

            Removing ->
                [ Html.div [ class "ph-then" ]
                    [ Person.still Person.S40 ctx.me
                    , Icon.icon "chevron-right" Icon.S16
                    , Person.still Person.S40 { id = ctx.me.id, name = ctx.me.name, src = Nothing, online = False }
                    ]
                , Html.p [ class "ph-note" ] [ Html.text "Your initial shows instead, in every workspace." ]
                , line model False
                , foot model { no = "Keep it", yes = "Remove", does = Remove, ready = True }
                ]
        )


{-| What will not be opened, and what would be.
-}
refusal : String -> Int -> ( String, String )
refusal why bytes =
    case why of
        "bytes" ->
            ( "That picture is too big", "It is " ++ String.fromInt (ceiling (toFloat bytes / 1000000)) ++ " MB. Choose one of 20 MB or less." )

        "pixels" ->
            ( "That picture is too big", "Choose one of 40 megapixels or less." )

        "heic" ->
            ( "This browser can't open HEIC", "Choose a PNG, JPEG or WebP." )

        "unreadable" ->
            ( "That picture can't be opened", "It may be damaged. Choose another." )

        _ ->
            ( "That file is not a picture", "Choose a PNG, JPEG or WebP." )


{-| The picture under its frame: held and moved by a mouse or a finger, by two
fingers, by the wheel, and by the keys while it has the focus.
-}
stage : { a | url : String, crop : Crop } -> Html Msg
stage it =
    Html.div
        [ class "ph-stage"
        , id "photo-stage"
        , attribute "tabindex" "0"
        , attribute "role" "application"
        , attribute "aria-label" "Your picture. Arrow keys move it, plus and minus zoom."
        , attribute "data-holds-pointer" ""
        , E.on "pointerdown" (held Pressed)
        , E.on "pointermove" (held Dragged)
        , E.on "pointerup" (D.map Lifted (D.field "pointerId" D.int))
        , E.on "pointercancel" (D.map Lifted (D.field "pointerId" D.int))
        , E.preventDefaultOn "wheel" (D.map2 (\by at -> ( Wheeled by at, True )) (D.field "deltaY" D.float) spot)
        , E.preventDefaultOn "keydown" (keyed it.crop)
        , E.onFocus (Focused True)
        , E.onBlur (Focused False)
        ]
        [ Html.div [ class "ph-at" ] [ picture it.url it.crop ]
        , Html.div [ class "ph-frame", attribute "aria-hidden" "true" ] []
        ]


keyed : Crop -> D.Decoder ( Msg, Bool )
keyed crop =
    D.map4 (\name shift ctrl alt -> ( { key = name, shift = shift }, ctrl || alt ))
        (D.field "key" D.string)
        (D.field "shiftKey" D.bool)
        (D.map2 (||) (D.field "ctrlKey" D.bool) (D.field "metaKey" D.bool))
        (D.field "altKey" D.bool)
        |> D.andThen
            (\( pressed, chord ) ->
                case ( chord, Crop.key pressed crop ) of
                    -- The key, not where it leads: two pressed before
                    -- the next draw are two steps.
                    ( False, Just _ ) ->
                        D.succeed ( Keyed pressed, True )

                    _ ->
                        D.fail "not one of the photo's keys"
            )


{-| A pointer's event: the first button of a mouse, a finger or a pen.
-}
held : (Int -> Crop.Point -> Msg) -> D.Decoder Msg
held toMsg =
    D.field "button" D.int
        |> D.andThen
            (\button ->
                if button <= 0 then
                    D.map2 toMsg (D.field "pointerId" D.int) spot

                else
                    D.fail "another button"
            )


{-| Where on the frame an event on the stage was. The frame stands this far in
from the stage's edge on every side (`.ph-at`).
-}
spot : D.Decoder Crop.Point
spot =
    let
        inset =
            24

        on x y width =
            let
                side =
                    max 1 (width - 2 * inset)
            in
            { x = (x - inset) / side, y = (y - inset) / side }
    in
    D.map3 on (D.field "offsetX" D.float) (D.field "offsetY" D.float) (D.at [ "currentTarget", "clientWidth" ] D.float)


{-| The picture in a box that shows the square and nothing else of it (or, on
the stage, lets the rest show around it).
-}
picture : String -> Crop -> Html msg
picture url crop =
    let
        at =
            Crop.place crop
    in
    Html.img
        [ A.src url
        , A.alt ""
        , A.draggable "false"
        , class "ph-img"
        , A.style "width" (String.fromFloat at.width ++ "%")
        , A.style "transform" ("translate(-" ++ String.fromFloat at.left ++ "%, -" ++ String.fromFloat at.up ++ "%)")
        ]
        []


slider : Bool -> Crop -> Html Msg
slider busy crop =
    Html.div [ class "ph-zoom" ]
        [ Icon.icon "photo" Icon.S16
        , Html.input
            [ A.type_ "range"
            , id "photo-zoom"
            , attribute "aria-label" "Zoom"
            , A.min "100"
            , A.max (String.fromFloat (100 * Crop.maxZoom))
            , A.step "1"
            , A.value (String.fromInt (round (100 * Crop.zoom crop)))
            , A.disabled busy
            , E.onInput (String.toFloat >> Maybe.withDefault 100 >> (\z -> Zoomed (z / 100)))
            ]
            []
        , Icon.icon "photo" Icon.S24
        ]


{-| How it will look, at the sizes it is shown: beside a message, and in the
account menu.
-}
look : { me : Person.Shown, role : Maybe String } -> { a | url : String, crop : Crop } -> Html Msg
look ctx it =
    let
        small size =
            Html.span [ class ("av-av is-person ph-small is-" ++ size), attribute "aria-hidden" "true" ] [ picture it.url it.crop ]
    in
    Html.div [ class "ph-look" ]
        [ Html.div [ class "ph-look-says" ]
            [ Html.div [ class "av-group-head" ]
                [ small "24"
                , Html.span [ class "av-name" ] [ Html.text ctx.me.name ]
                , case ctx.role of
                    Just role ->
                        Html.span [ class "av-role", classList [ ( "is-owner", role == "OWNER" ) ] ] [ Html.text role ]

                    Nothing ->
                        Html.text ""
                ]
            , Html.p [ class "ph-look-text" ] [ Html.text "How you will look." ]
            ]
        , small "40"
        ]


{-| One line, always laid out: why it was not saved, or the keys while the
picture has the focus.
-}
line : Dialog -> Bool -> Html Msg
line model keys =
    Html.p [ class "ph-line", id "photo-line", attribute "role" "alert", classList [ ( "is-error", model.error /= Nothing ) ] ]
        [ Html.text
            (case ( model.error, keys ) of
                ( Just e, _ ) ->
                    e

                ( Nothing, True ) ->
                    "Arrow keys move it, + and - zoom."

                ( Nothing, False ) ->
                    ""
            )
        ]


{-| The dialog with no picture in it (one being opened, or refused), in the
size of the one that has it: its parts held, unseen.
-}
blank : { id_ : String, title : String, note : String, icon : String } -> List (Html Msg)
blank said =
    [ Html.div [ class "ph-stage is-blank", id said.id_, attribute "role" "alert" ]
        [ Icon.icon said.icon Icon.S24
        , Html.p [ class "ph-blank-title" ] [ Html.text said.title ]
        , Html.p [ class "ph-note" ] [ Html.text said.note ]
        ]
    , Html.div [ class "ph-held", attribute "aria-hidden" "true" ] []
    ]


foot : Dialog -> { no : String, yes : String, does : Msg, ready : Bool } -> Html Msg
foot model it =
    Html.div [ class "ph-foot" ]
        [ Html.button [ A.type_ "button", id "photo-no", class "av-btn-secondary", E.onClick Close ] [ Html.text it.no ]
        , Html.button
            [ A.type_ "button"
            , id "photo-yes"
            , class "av-btn-primary"
            , classList [ ( "is-busy", model.busy /= Nothing ) ]
            , A.disabled (model.busy /= Nothing || not it.ready)
            , attribute "aria-busy"
                (if model.busy /= Nothing then
                    "true"

                 else
                    "false"
                )
            , E.onClick it.does
            ]
            [ Html.text it.yes ]
        ]
