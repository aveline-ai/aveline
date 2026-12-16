module Workspace.Http exposing
    ( Error(..)
    , errorCode
    , errorMessage
    , get
    , lost
    , parseBody
    , post
    , refusedAsForged
    , send
    , sendParts
    , unshown
    )

{-| The Workspace's HTTP: JSON reads and writes and the multipart send,
each carrying the page's CSRF token in `x-csrf-token`.

Every answer uses one envelope: `{ok: true, ...payload}` on success,
`{ok: false, error: {code, message}}` on failure, non-2xx statuses
included, which is why the body is parsed here rather than leaning on
`Http.BadStatus`.

A write the server refuses as forged (403, code `csrf`) is not one: the
token it carried is older than the session (a phone dropped the session
cookie under a tab left open). It asks `Config.csrfRefresh` for the token
the session has now and sends the write once more with it; the reader sees
nothing.

-}

import Http
import Json.Decode as D exposing (Decoder)
import Json.Encode as E
import Task exposing (Task)
import Workspace.Config exposing (Config)


type Error
    = ApiError { code : String, message : String }
    | NetworkError
    | DecodeError String


{-| A write's answer, when it failed: what was not done, and why.
-}
lost : String -> Result Error a -> Maybe String
lost what result =
    case result of
        Ok _ ->
            Nothing

        Err e ->
            Just (what ++ ". " ++ errorMessage e)


{-| The same of a key or a link, shown once as it is made: what was made and
is not to be seen any more, and never the thing itself.
-}
unshown : String -> Result Error a -> Maybe String
unshown what result =
    case result of
        Ok _ ->
            Just (what ++ " was made but not shown: make another.")

        Err _ ->
            lost (what ++ " was not made") result


{-| What to show the reader. An API error is already a sentence.
-}
errorMessage : Error -> String
errorMessage err =
    case err of
        ApiError e ->
            e.message

        NetworkError ->
            "Lost the connection. Try again."

        DecodeError _ ->
            "Unexpected response from the server."


{-| The machine-readable half, for the few places that branch on it
(`not_found` is the unknown page).
-}
errorCode : Error -> String
errorCode err =
    case err of
        ApiError e ->
            e.code

        NetworkError ->
            "network_error"

        DecodeError _ ->
            "decode_error"


get : Config -> String -> Decoder a -> (Result Error a -> msg) -> Cmd msg
get config path decoder toMsg =
    send config "GET" path Nothing decoder toMsg


post : Config -> String -> E.Value -> Decoder a -> (Result Error a -> msg) -> Cmd msg
post config path body decoder toMsg =
    send config "POST" path (Just body) decoder toMsg


send : Config -> String -> String -> Maybe E.Value -> Decoder a -> (Result Error a -> msg) -> Cmd msg
send config method path maybeBody decoder toMsg =
    attempt config.csrf method path maybeBody
        |> Task.andThen
            (\response ->
                if refusedAsForged response then
                    currentCsrf config
                        |> Task.andThen (\csrf -> attempt csrf method path maybeBody)

                else
                    Task.succeed response
            )
        |> Task.perform (readEnvelope decoder >> toMsg)


{-| A POST with a multipart body (a message with images), the same token
and the same one retry on a forged refusal.
-}
sendParts : Config -> String -> List Http.Part -> Decoder a -> (Result Error a -> msg) -> Cmd msg
sendParts config path parts decoder toMsg =
    let
        go csrf =
            Http.task
                { method = "POST"
                , headers = [ Http.header "x-csrf-token" csrf ]
                , url = path
                , body = Http.multipartBody parts
                , resolver = Http.stringResolver Ok
                , timeout = Just 120000
                }
    in
    go config.csrf
        |> Task.andThen
            (\response ->
                if refusedAsForged response then
                    currentCsrf config |> Task.andThen go

                else
                    Task.succeed response
            )
        |> Task.perform (readEnvelope decoder >> toMsg)


attempt : String -> String -> String -> Maybe E.Value -> Task Never (Http.Response String)
attempt csrf method path maybeBody =
    Http.task
        { method = method
        , headers = [ Http.header "x-csrf-token" csrf ]
        , url = path
        , body =
            case maybeBody of
                Just value ->
                    Http.jsonBody value

                Nothing ->
                    Http.emptyBody
        , resolver = Http.stringResolver Ok
        , timeout = Just 30000
        }


{-| The server's answer to a write whose token matches no session.
Exposed for the tests.
-}
refusedAsForged : Http.Response String -> Bool
refusedAsForged response =
    case response of
        Http.BadStatus_ metadata body ->
            metadata.statusCode == 403 && (D.decodeString (D.at [ "error", "code" ] D.string) body == Ok "csrf")

        _ ->
            False


{-| The session's CSRF token as the server has it now (`Config.csrfRefresh`
answers `{"csrf": "..."}`), or the one we had when it cannot say.
-}
currentCsrf : Config -> Task Never String
currentCsrf config =
    case config.csrfRefresh of
        Nothing ->
            Task.succeed config.csrf

        Just url ->
            Http.task
                { method = "GET"
                , headers = []
                , url = url
                , body = Http.emptyBody
                , resolver =
                    Http.stringResolver
                        (\response ->
                            case response of
                                Http.GoodStatus_ _ body ->
                                    Ok (D.decodeString (D.field "csrf" D.string) body |> Result.withDefault config.csrf)

                                _ ->
                                    Ok config.csrf
                        )
                , timeout = Just 30000
                }


readEnvelope : Decoder a -> Http.Response String -> Result Error a
readEnvelope decoder response =
    case response of
        Http.GoodStatus_ _ body ->
            parseBody decoder body

        Http.BadStatus_ _ body ->
            parseBody decoder body

        Http.NetworkError_ ->
            Err NetworkError

        Http.Timeout_ ->
            Err NetworkError

        Http.BadUrl_ url ->
            Err (DecodeError ("bad url: " ++ url))


{-| The envelope, unwrapped. Exposed for the decoder tests.
-}
parseBody : Decoder a -> String -> Result Error a
parseBody decoder body =
    case D.decodeString (D.field "ok" D.bool) body of
        Ok True ->
            D.decodeString decoder body
                |> Result.mapError (D.errorToString >> DecodeError)

        Ok False ->
            case D.decodeString envelopeErrorDecoder body of
                Ok e ->
                    Err (ApiError e)

                Err _ ->
                    Err (DecodeError "malformed error envelope")

        Err e ->
            Err (DecodeError (D.errorToString e))


envelopeErrorDecoder : Decoder { code : String, message : String }
envelopeErrorDecoder =
    D.field "error"
        (D.map2 (\c m -> { code = c, message = m })
            (D.field "code" D.string)
            (D.field "message" D.string)
        )
