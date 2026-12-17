module Session exposing
    ( Me
    , Place
    , Role(..)
    , Session
    , Signup(..)
    , User
    , addPlace
    , decoder
    , dropPlace
    , isAccount
    , isGuest
    , logoUrl
    , photoUrl
    , placeDecoder
    , roleLabel
    , userDecoder
    , username
    , withCsrf
    , withLogo
    , withPhoto
    , withPlaces
    , withRole
    , withUser
    , workspaces
    )

{-| What the app knows about the browser reading it, from the shell's
flags: the CSRF token for writes, who is reading (`<meta name="me">`:
`{signed_in, id, username, photo, workspaces, signup}`, never the email;
`AvelineWeb.Who`), and the instance's sign-up mode (`signup`), which a
signed-out page words itself by (`Ui.SignIn`).
There is one colour scheme, dark (decision 15): nothing to carry.

`me` is Nothing when the shell carried none; the app then draws neither a
guest's parts nor an account's until `/papi/me` answers (asked on every
boot). A sign-in or a log-out sets it at once (`withUser`).

-}

import Json.Decode as D exposing (Decoder)


type alias Session =
    { csrf : String
    , me : Maybe Me
    , signup : Signup
    }


{-| Who may make an account on this instance (`SIGNUP`; docs/identity.md,
"Sign-up mode"): anyone, only a browser holding a workspace's invite link,
or nobody (the operator makes accounts). An instance's, the same for every
reader; it decides words only, never what the server answers.
-}
type Signup
    = SignupOpen
    | SignupInvite
    | SignupClosed


{-| Who is reading, as the shell and the bar draw it. `id` is their account's,
`photo` their photo's version (read at `photoUrl`; Nothing: their initial).
-}
type alias Me =
    { signedIn : Bool
    , username : Maybe String
    , workspaces : List Place
    , id : Maybe String
    , photo : Maybe Int
    }


{-| A workspace as the reader holds it: `logo` is its logo's version (the
image is read at `logoUrl`; Nothing: the mark stands in), `default`
whether a fresh load of `/` opens it for this reader.
-}
type alias Place =
    { id : String
    , slug : String
    , name : String
    , role : Role
    , logo : Maybe Int
    , default : Bool
    }


{-| Where a workspace's logo is read (a member's door; the version in the
address changes with every new logo, so a kept copy is never stale).
-}
logoUrl : { a | slug : String, logo : Maybe Int } -> Maybe String
logoUrl place =
    Maybe.map (\version -> "/papi/workspaces/" ++ place.slug ++ "/logo/" ++ String.fromInt version) place.logo


{-| Where the reader's own photo is read, in a workspace or in none (their own
door; a new photo has a new address).
-}
photoUrl : Session -> Maybe String
photoUrl session =
    session.me
        |> Maybe.andThen .photo
        |> Maybe.map (\version -> "/papi/me/photo/" ++ String.fromInt version)


type Role
    = Owner
    | Member


{-| The account as its own browser is told it (`/papi/me`, a sign-in's
answer, a rename's): its email is its own business, never on a first frame.
-}
type alias User =
    { email : String
    , username : String
    , workspaces : List Place
    , id : Maybe String
    , photo : Maybe Int

    -- their time zone's name, once a browser of theirs has said it (`Zone`)
    , zone : Maybe String
    }


decoder : Decoder Session
decoder =
    D.map3 Session
        (D.field "csrf" D.string)
        (D.field "me" (D.nullable meDecoder))
        -- A shell that names no mode (or one this build does not know) is
        -- worded as closed: never invite a sign-up the instance refuses.
        (D.oneOf [ D.at [ "me", "signup" ] signupDecoder, D.succeed SignupClosed ])


signupDecoder : Decoder Signup
signupDecoder =
    D.string
        |> D.andThen
            (\mode ->
                case mode of
                    "open" ->
                        D.succeed SignupOpen

                    "invite" ->
                        D.succeed SignupInvite

                    "closed" ->
                        D.succeed SignupClosed

                    other ->
                        D.fail ("unknown sign-up mode " ++ other)
            )


meDecoder : Decoder Me
meDecoder =
    D.map5 Me
        (D.field "signed_in" D.bool)
        (D.field "username" (D.nullable D.string))
        (D.oneOf [ D.field "workspaces" (D.list placeDecoder), D.succeed [] ])
        -- An older server names neither.
        (D.oneOf [ D.field "id" (D.nullable D.string), D.succeed Nothing ])
        (D.oneOf [ D.field "photo" (D.nullable D.int), D.succeed Nothing ])


userDecoder : Decoder User
userDecoder =
    D.map6 User
        (D.field "email" D.string)
        (D.field "username" D.string)
        (D.oneOf [ D.field "workspaces" (D.list placeDecoder), D.succeed [] ])
        -- An older server names none of these.
        (D.oneOf [ D.field "id" (D.nullable D.string), D.succeed Nothing ])
        (D.oneOf [ D.field "photo" (D.nullable D.int), D.succeed Nothing ])
        (D.oneOf [ D.field "zone" (D.nullable D.string), D.succeed Nothing ])


placeDecoder : Decoder Place
placeDecoder =
    D.map6 Place
        (D.field "id" D.string)
        (D.field "slug" D.string)
        (D.field "name" D.string)
        (D.field "role" roleDecoder)
        -- An older server names neither: no logo, no default.
        (D.oneOf [ D.field "logo" (D.nullable D.int), D.succeed Nothing ])
        (D.oneOf [ D.field "default" D.bool, D.succeed False ])


roleDecoder : Decoder Role
roleDecoder =
    D.string
        |> D.andThen
            (\role ->
                case role of
                    "owner" ->
                        D.succeed Owner

                    "member" ->
                        D.succeed Member

                    other ->
                        D.fail ("unknown role " ++ other)
            )


roleLabel : Role -> String
roleLabel role =
    case role of
        Owner ->
            "Owner"

        Member ->
            "Member"


{-| What the server just said about this browser: an account, or nobody.
-}
withUser : Maybe User -> Session -> Session
withUser user session =
    { session
        | me =
            Just
                (case user of
                    Just account ->
                        { signedIn = True, username = Just account.username, workspaces = account.workspaces, id = account.id, photo = account.photo }

                    Nothing ->
                        { signedIn = False, username = Nothing, workspaces = [], id = Nothing, photo = Nothing }
                )
    }


{-| A workspace this reader just made.
-}
addPlace : Place -> Session -> Session
addPlace place session =
    { session
        | me =
            Maybe.map
                (\me -> { me | workspaces = List.sortBy (.name >> String.toLower) (place :: List.filter (\p -> p.slug /= place.slug) me.workspaces) })
                session.me
    }


{-| A workspace this reader is no longer in (removed, or they left).
-}
dropPlace : String -> Session -> Session
dropPlace slug session =
    { session | me = Maybe.map (\me -> { me | workspaces = List.filter (\p -> p.slug /= slug) me.workspaces }) session.me }


{-| The reader's role in a workspace changed (the `role` event).
-}
withRole : String -> Role -> Session -> Session
withRole slug role session =
    { session
        | me =
            Maybe.map
                (\me ->
                    { me
                        | workspaces =
                            List.map
                                (\p ->
                                    if p.slug == slug then
                                        { p | role = role }

                                    else
                                        p
                                )
                                me.workspaces
                    }
                )
                session.me
    }


{-| A workspace's logo changed (set: its new version; removed: Nothing).
-}
withLogo : String -> Maybe Int -> Session -> Session
withLogo slug logo session =
    { session
        | me =
            Maybe.map
                (\me ->
                    { me
                        | workspaces =
                            List.map
                                (\p ->
                                    if p.slug == slug then
                                        { p | logo = logo }

                                    else
                                        p
                                )
                                me.workspaces
                    }
                )
                session.me
    }


{-| An account's photo is this now (Nothing: none), if it is the reader's.
-}
withPhoto : String -> Maybe Int -> Session -> Session
withPhoto id photo session =
    { session
        | me =
            Maybe.map
                (\me ->
                    if me.id == Just id then
                        { me | photo = photo }

                    else
                        me
                )
                session.me
    }


{-| The reader's workspaces as the server just said them (a default set
or cleared).
-}
withPlaces : List Place -> Session -> Session
withPlaces places session =
    { session | me = Maybe.map (\me -> { me | workspaces = places }) session.me }


{-| The session's CSRF token as the server has it now.
-}
withCsrf : String -> Session -> Session
withCsrf csrf session =
    if String.isEmpty csrf then
        session

    else
        { session | csrf = csrf }


isAccount : Session -> Bool
isAccount session =
    Maybe.map .signedIn session.me |> Maybe.withDefault False


{-| Whether the server has said this browser is signed out. While it has
said nothing, it is neither.
-}
isGuest : Session -> Bool
isGuest session =
    Maybe.map (not << .signedIn) session.me |> Maybe.withDefault False


username : Session -> Maybe String
username session =
    Maybe.andThen .username session.me


workspaces : Session -> List Place
workspaces session =
    Maybe.map .workspaces session.me |> Maybe.withDefault []
