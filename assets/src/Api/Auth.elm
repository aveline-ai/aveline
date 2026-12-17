module Api.Auth exposing
    ( Me
    , SignedIn
    , fetchMe
    , logout
    , logoutEverywhere
    , rename
    , sayZone
    , start
    , withCode
    , withLink
    )

{-| Signing in, over `/papi/auth/*`, and who this browser is (`/papi/me`).
Every call that changes who a browser is is a POST with the page's CSRF
token (`Api`): a GET never signs anyone in.
-}

import Api exposing (Error)
import Json.Decode as D exposing (Decoder)
import Json.Encode as E
import Session exposing (Session, User)


{-| A sign-in that went through: where the browser was when it asked, the
account, whether this sign-in made it, and the fresh session's CSRF token.
-}
type alias SignedIn =
    { next : String
    , user : User
    , new : Bool
    , csrf : String
    }


type alias Me =
    { csrf : String
    , user : Maybe User
    }


fetchMe : Session -> (Result Error Me -> msg) -> Cmd msg
fetchMe session toMsg =
    Api.get session
        "/papi/me"
        (D.map2 Me
            (D.oneOf [ D.field "csrf" D.string, D.succeed "" ])
            (D.field "user" (D.nullable Session.userDecoder))
        )
        toMsg


{-| Ask for the mail. The answer is `ok` whatever the address.
-}
start : Session -> { email : String, next : String, invite : Maybe String } -> (Result Error () -> msg) -> Cmd msg
start session { email, next, invite } toMsg =
    Api.post session
        "/papi/auth/start"
        (E.object
            (( "email", E.string email )
                :: (case invite of
                        -- From an invite's page: the link, and no `next`
                        -- (the server ignores one under /invite/; the
                        -- answer's next is /invite/continue).
                        Just token ->
                            [ ( "invite", E.string token ) ]

                        Nothing ->
                            [ ( "next", E.string next ) ]
                   )
            )
        )
        (D.succeed ())
        toMsg


withCode : Session -> { email : String, code : String } -> (Result Error SignedIn -> msg) -> Cmd msg
withCode session { email, code } toMsg =
    Api.post session
        "/papi/auth/code"
        (E.object [ ( "email", E.string email ), ( "code", E.string code ) ])
        signedInDecoder
        toMsg


withLink : Session -> String -> (Result Error SignedIn -> msg) -> Cmd msg
withLink session token toMsg =
    Api.post session "/papi/auth/link" (E.object [ ( "token", E.string token ) ]) signedInDecoder toMsg


{-| End this browser's session. The answer is the fresh session's CSRF token.
-}
logout : Session -> (Result Error String -> msg) -> Cmd msg
logout session toMsg =
    Api.post session "/papi/auth/logout" (E.object []) (D.oneOf [ D.field "csrf" D.string, D.succeed "" ]) toMsg


{-| End every session of this account, on every browser. The answer is
this browser's fresh CSRF token.
-}
logoutEverywhere : Session -> (Result Error String -> msg) -> Cmd msg
logoutEverywhere session toMsg =
    Api.post session "/papi/auth/logout-everywhere" (E.object []) (D.oneOf [ D.field "csrf" D.string, D.succeed "" ]) toMsg


rename : Session -> String -> (Result Error User -> msg) -> Cmd msg
rename session name toMsg =
    Api.post session "/papi/me/username" (E.object [ ( "username", E.string name ) ]) (D.field "user" Session.userDecoder) toMsg


{-| The time zone this browser is in (`Zone`). Nothing on the page waits for
it, and nothing is said if it fails.
-}
sayZone : Session -> String -> (Result Error () -> msg) -> Cmd msg
sayZone session zone toMsg =
    Api.post session "/papi/me/zone" (E.object [ ( "zone", E.string zone ) ]) (D.succeed ()) toMsg


signedInDecoder : Decoder SignedIn
signedInDecoder =
    D.map4 SignedIn
        (D.oneOf [ D.field "next" D.string, D.succeed "/" ])
        (D.field "user" Session.userDecoder)
        (D.oneOf [ D.field "new" D.bool, D.succeed False ])
        (D.oneOf [ D.field "csrf" D.string, D.succeed "" ])
