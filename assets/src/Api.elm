module Api exposing
    ( Error(..)
    , delete
    , errorCode
    , errorMessage
    , get
    , post
    , postFile
    , refusedAsForged
    )

{-| HTTP core for the /papi endpoints.

Every response uses one envelope: `{ok: true, ...payload}` on success,
`{ok: false, error: {code, message}}` on failure -- including non-2xx
statuses, which is why the body is parsed here rather than leaning on
`Http.BadStatus`.

Requests go same-origin, so the session cookie rides along with every one
of them and identity needs nothing from the client. Writes carry the
page's CSRF token in `x-csrf-token`.

-}

import File exposing (File)
import Http
import Json.Decode as D exposing (Decoder)
import Json.Encode as E
import Session exposing (Session)
import Task exposing (Task)


type Error
    = ApiError { code : String, message : String }
    | NetworkError
    | DecodeError String


{-| What to show a visitor. An API error is already a sentence.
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
(`validation_failed` is the server's refusal; anything else spent nothing).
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


get : Session -> String -> Decoder a -> (Result Error a -> msg) -> Cmd msg
get session path decoder toMsg =
    send session "GET" path Http.emptyBody decoder toMsg


post : Session -> String -> E.Value -> Decoder a -> (Result Error a -> msg) -> Cmd msg
post session path body decoder toMsg =
    send session "POST" path (Http.jsonBody body) decoder toMsg


{-| A file as the whole body, under its own type (a photo: the server reads
it, no parser).
-}
postFile : Session -> String -> File -> Decoder a -> (Result Error a -> msg) -> Cmd msg
postFile session path file decoder toMsg =
    sendFor 70000 session "POST" path (Http.fileBody file) decoder toMsg


delete : Session -> String -> Decoder a -> (Result Error a -> msg) -> Cmd msg
delete session path decoder toMsg =
    send session "DELETE" path Http.emptyBody decoder toMsg


{-| A request with the session's CSRF token and the usual timeout.

A write the server refuses as forged (403, code `csrf`) is not one: the
token it carried is older than the session (a phone dropped the session
cookie under a tab left open). It asks `/papi/me` for the token the session
has now and sends the write once more with it; the reader sees nothing.
The shell's next `/papi/me` puts that token in the session for every write
after.

-}
send : Session -> String -> String -> Http.Body -> Decoder a -> (Result Error a -> msg) -> Cmd msg
send =
    sendFor 30000


{-| `send`, given up after so many milliseconds.
-}
sendFor : Float -> Session -> String -> String -> Http.Body -> Decoder a -> (Result Error a -> msg) -> Cmd msg
sendFor patience session method path body decoder toMsg =
    attempt patience session.csrf method path body
        |> Task.andThen
            (\response ->
                if refusedAsForged response then
                    currentCsrf session.csrf
                        |> Task.andThen (\csrf -> attempt patience csrf method path body)

                else
                    Task.succeed response
            )
        |> Task.perform (readEnvelope decoder >> toMsg)


attempt : Float -> String -> String -> String -> Http.Body -> Task Never (Http.Response String)
attempt patience csrf method path body =
    Http.task
        { method = method
        , headers = [ Http.header "x-csrf-token" csrf, Http.header "accept" "application/json" ]
        , url = path
        , body = body
        , resolver = Http.stringResolver Ok
        , timeout = Just patience
        }


{-| The server's answer to a write whose token matches no session.
-}
refusedAsForged : Http.Response String -> Bool
refusedAsForged response =
    case response of
        Http.BadStatus_ metadata body ->
            metadata.statusCode == 403 && (D.decodeString (D.at [ "error", "code" ] D.string) body == Ok "csrf")

        _ ->
            False


{-| The session's CSRF token as the server has it now, or the one we had
when it cannot say.
-}
currentCsrf : String -> Task Never String
currentCsrf fallback =
    Http.task
        { method = "GET"
        , headers = [ Http.header "accept" "application/json" ]
        , url = "/papi/me"
        , body = Http.emptyBody
        , resolver =
            Http.stringResolver
                (\response ->
                    case response of
                        Http.GoodStatus_ _ body ->
                            Ok (D.decodeString (D.field "csrf" D.string) body |> Result.withDefault fallback)

                        _ ->
                            Ok fallback
                )
        , timeout = Just 30000
        }


readEnvelope : Decoder a -> Http.Response String -> Result Error a
readEnvelope decoder response =
    case response of
        Http.GoodStatus_ _ body ->
            parse decoder body

        Http.BadStatus_ _ body ->
            parse decoder body

        Http.NetworkError_ ->
            Err NetworkError

        Http.Timeout_ ->
            Err NetworkError

        Http.BadUrl_ url ->
            Err (DecodeError ("bad url: " ++ url))


parse : Decoder a -> String -> Result Error a
parse decoder body =
    case D.decodeString (D.field "ok" D.bool) body of
        Ok True ->
            D.decodeString decoder body |> Result.mapError (D.errorToString >> DecodeError)

        Ok False ->
            D.decodeString (D.field "error" errorDecoder) body
                |> Result.mapError (D.errorToString >> DecodeError)
                |> Result.andThen (ApiError >> Err)

        Err e ->
            Err (DecodeError (D.errorToString e))


errorDecoder : Decoder { code : String, message : String }
errorDecoder =
    D.map2 (\code message -> { code = code, message = message })
        (D.field "code" D.string)
        (D.field "message" D.string)
