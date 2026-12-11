module Session exposing (Session, SignupMode(..), User, closedMessage, decoder, repoUrl)

{-| Server-injected bootstrap state. STABLE shared surface — page agents
must not edit this file; report needs instead.
-}

import Json.Decode as Decode exposing (Decoder)


type alias User =
    { id : String
    , username : String
    }


type alias Session =
    { csrf : String
    , user : Maybe User
    , signup : SignupMode
    , host : String
    , url : String
    }


{-| Who may create an account on this instance (env `SIGNUP`). The pages
only use it to hide sign-up links; the server enforces it.
-}
type SignupMode
    = SignupOpen
    | SignupInvite
    | SignupClosed


{-| The sentence shown wherever sign-up is refused (the server's
`Aveline.Config.signup_closed_message/0` says the same).
-}
closedMessage : String
closedMessage =
    "Sign-up is closed on this instance. Aveline is self-hosted:"


repoUrl : String
repoUrl =
    "https://github.com/aveline-ai/aveline"


decoder : Decoder Session
decoder =
    Decode.map5 Session
        (Decode.field "csrf" Decode.string)
        (Decode.field "user" (Decode.nullable userDecoder))
        (Decode.oneOf [ Decode.field "signup" signupDecoder, Decode.succeed SignupOpen ])
        (Decode.oneOf [ Decode.field "host" Decode.string, Decode.succeed "" ])
        (Decode.oneOf [ Decode.field "url" Decode.string, Decode.succeed "" ])


signupDecoder : Decoder SignupMode
signupDecoder =
    Decode.string
        |> Decode.map
            (\s ->
                case s of
                    "invite" ->
                        SignupInvite

                    "closed" ->
                        SignupClosed

                    _ ->
                        SignupOpen
            )


userDecoder : Decoder User
userDecoder =
    Decode.map2 User
        (Decode.field "id" Decode.string)
        (Decode.field "username" Decode.string)
