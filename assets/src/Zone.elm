port module Zone exposing (Model, looked, next, seen, start, told)

{-| The reader's time zone, said to the server by the browser they use
(docs/client.md, "A person's card"), with no word about it on the page: the
people they share a workspace with see what time it is for them.

It is said when it is not what the account has, as the page opens and as
the reader comes back to its tab. So of two devices in two zones the one
last opened or come back to wins, and neither writes while it only lies
there; and one page says it once in ten minutes at most, however often its
reader goes back and forth.

-}

import Json.Decode as D


{-| From `app.js`, each time the tab is looked at: `{zone, at}`.
-}
port zoneSeen : (D.Value -> msg) -> Sub msg


{-| `here`: this browser's zone, as it was `at` (milliseconds) when last
looked at. `account`: what the account has, once that is known.
-}
type alias Model =
    { here : String
    , at : Int
    , looking : Bool
    , account : Maybe (Maybe String)
    , saidAt : Maybe Int
    }


start : { zone : String, at : Int, hidden : Bool } -> Model
start flags =
    { here = flags.zone, at = flags.at, looking = not flags.hidden, account = Nothing, saidAt = Nothing }


{-| The tab is looked at. `account`: what the account has now, if the page
knows it better than the last answer did.
-}
looked : { zone : String, at : Int } -> Maybe (Maybe String) -> Model -> Model
looked now account model =
    { model
        | here = now.zone
        , at = now.at
        , looking = True
        , account =
            if account == Nothing then
                model.account

            else
                account
    }


{-| What an answer says the account has; Nothing: nobody is signed in.
-}
told : Maybe (Maybe String) -> Model -> Model
told account model =
    if account == Nothing then
        { model | account = Nothing, saidAt = Nothing }

    else
        { model | account = account }


{-| The zone to say now, if one is to be said, and the page once it has.
-}
next : Model -> Maybe ( Model, String )
next model =
    let
        lately =
            model.saidAt |> Maybe.map (\at -> model.at - at < 600000) |> Maybe.withDefault False

        another =
            model.account |> Maybe.map (\had -> had /= Just model.here) |> Maybe.withDefault False
    in
    if another && model.looking && model.here /= "" && not lately then
        Just ( { model | account = Just (Just model.here), saidAt = Just model.at }, model.here )

    else
        Nothing


seen : (Maybe { zone : String, at : Int } -> msg) -> Sub msg
seen toMsg =
    zoneSeen
        (D.decodeValue (D.map2 (\zone at -> { zone = zone, at = at }) (D.field "zone" D.string) (D.field "at" D.int))
            >> Result.toMaybe
            >> toMsg
        )
