module Page.Home exposing (Model, Msg, Out(..), init, update, view)

{-| `/`: an account's workspaces (or the invitation to make the first),
and for a stranger, signing in, right on the page.
-}

import Html exposing (Html)
import Html.Attributes exposing (class, href, id)
import Session exposing (Place, Session)
import Ui.SignIn as SignIn


type alias Model =
    { signIn : SignIn.Model

    -- one plain line from where the reader came (a workspace they are no
    -- longer in), shown above the page
    , notice : Maybe String
    }


type Msg
    = SignInMsg SignIn.Msg


type Out
    = NoOut
    | SignedIn Session.User String
    | Renamed Session.User
    | Go String


init : Session -> Maybe String -> ( Model, Cmd Msg )
init session notice =
    let
        ( signIn, focus ) =
            SignIn.init { next = "/", email = "" }
    in
    ( { signIn = signIn, notice = notice }
    , if Session.isGuest session then
        Cmd.map SignInMsg focus

      else
        Cmd.none
    )


update : Session -> Msg -> Model -> ( Model, Cmd Msg, Out )
update session (SignInMsg sub) model =
    let
        ( signIn, cmd, out ) =
            SignIn.update session sub model.signIn
    in
    ( { model | signIn = signIn }
    , Cmd.map SignInMsg cmd
    , case out of
        SignIn.NoOut ->
            NoOut

        SignIn.SignedIn user csrf ->
            SignedIn user csrf

        SignIn.Renamed user ->
            Renamed user

        SignIn.Continue next ->
            Go next
    )


view : Session -> Model -> Html Msg
view session model =
    case session.me of
        Nothing ->
            Html.section [ id "home", class "av-section" ] []

        Just me ->
            if me.signedIn && not (SignIn.won model.signIn) then
                Html.section [ id "home", class "av-section" ]
                    (noticeView model
                        ++ Html.h1 [ class "av-h1" ] [ Html.text "Your workspaces" ]
                        :: (case me.workspaces of
                                [] ->
                                    [ Html.div [ id "home-empty", class "av-blank" ]
                                        [ Html.p [ class "av-blank-title" ] [ Html.text "No workspaces yet" ]
                                        , Html.p [ class "av-blank-note" ] [ Html.text "A workspace is one project: its people, its agents, its chat and its docs." ]
                                        , Html.a [ href "/new", id "home-create", class "fm-btn" ] [ Html.text "Create your first workspace" ]
                                        ]
                                    ]

                                places ->
                                    [ Html.ul [ id "home-workspaces", class "av-places" ] (List.map card places)
                                    , Html.a [ href "/new", id "home-new", class "fm-btn fm-btn-quiet" ] [ Html.text "New workspace" ]
                                    ]
                           )
                    )

            else
                Html.section [ id "home", class "av-section av-narrow" ]
                    [ Html.p [ class "av-lede" ] [ Html.text "Aveline: where a project's people and its agents work together." ]
                    , Html.div [ class "av-sheet" ] [ Html.map SignInMsg (SignIn.view model.signIn) ]
                    ]


noticeView : Model -> List (Html msg)
noticeView model =
    case model.notice of
        Just line ->
            [ Html.p [ class "av-home-notice", id "home-notice", Html.Attributes.attribute "role" "status" ] [ Html.text line ] ]

        Nothing ->
            []


card : Place -> Html msg
card place =
    Html.li []
        [ Html.a [ href ("/w/" ++ place.slug), class "av-place", Html.Attributes.attribute "data-slug" place.slug ]
            [ Html.span [ class "av-place-name" ] [ Html.text place.name ]
            , Html.span [ class "av-place-meta" ] [ Html.text ("/w/" ++ place.slug ++ " · " ++ Session.roleLabel place.role) ]
            ]
        ]
