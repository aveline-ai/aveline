module OnlineTest exposing (suite)

{-| What the lobby says of who is online, put together (`Workspace.Online`),
and the dot and the words for it (`Ui.Person`).
-}

import Expect
import Json.Decode as D
import Test exposing (Test, describe, test)
import Test.Html.Query as Query
import Test.Html.Selector exposing (class, text)
import Ui.Person as Person
import Workspace.Online as Online exposing (Online)
import Workspace.PersonCard as PersonCard


all : List Online.Line -> Online
all =
    List.foldl Online.heard Online.start


whole : List String -> Online.Line
whole on =
    { on = on, off = [], whole = True }


change : List String -> List String -> Online.Line
change on off =
    { on = on, off = off, whole = False }


suite : Test
suite =
    describe "Who is online"
        [ describe "as it is heard"
            ([ ( "nothing yet", [], ( Nothing, Nothing ) )
             , ( "the whole", [ whole [ "a" ] ], ( Just True, Just False ) )
             , ( "nobody", [ whole [] ], ( Just False, Just False ) )
             , ( "one comes", [ whole [ "a" ], change [ "b" ] [] ], ( Just True, Just True ) )
             , ( "one goes", [ whole [ "a", "b" ], change [] [ "a" ] ], ( Just False, Just True ) )
             , ( "both in one line", [ whole [ "a" ], change [ "b" ] [ "a" ] ], ( Just False, Just True ) )
             , ( "said twice", [ whole [ "a" ], change [ "a" ] [], change [] [ "b" ] ], ( Just True, Just False ) )
             , ( "the whole again, after a drop", [ whole [ "a" ], whole [ "b" ] ], ( Just False, Just True ) )
             , ( "a server just begun says of nobody that they are away", [ change [ "a" ] [] ], ( Just True, Nothing ) )
             , ( "nor puts out a dot there was", [ whole [ "a", "b" ], change [ "a" ] [] ], ( Just True, Just True ) )
             , ( "until it knows", [ whole [ "a", "b" ], change [ "a" ] [], whole [ "a" ] ], ( Just True, Just False ) )
             ]
                |> List.map (\( name, lines, is ) -> test name (\_ -> ( Online.is "a" (all lines), Online.is "b" (all lines) ) |> Expect.equal is))
            )
        , test "a line as the lobby says it" <|
            \_ ->
                D.decodeString Online.decoder """{"on":["a"],"off":["b"],"whole":false}"""
                    |> Expect.equal (Ok (change [ "a" ] [ "b" ]))
        , describe "as it is shown"
            [ test "online: one dot, with a photo or without" <|
                \_ ->
                    [ Nothing, Just "/p/1" ]
                        |> List.map (\src -> Person.view Person.S24 (maya src True) |> Query.fromHtml |> Query.findAll [ class "av-av-dot" ] |> Query.count (Expect.equal 1))
                        |> List.filter ((/=) Expect.pass)
                        |> Expect.equal []
            , test "away: nothing" <|
                \_ -> Person.view Person.S24 (maya Nothing False) |> Query.fromHtml |> Query.hasNot [ class "av-av-dot" ]
            , test "the reader's own has it too" <|
                \_ -> Person.still Person.S24 (maya Nothing True) |> Query.fromHtml |> Query.has [ class "av-av-dot" ]
            , test "the card's large one says it in words alone" <|
                \_ -> Person.still Person.Large (maya Nothing True) |> Query.fromHtml |> Query.hasNot [ class "av-av-dot" ]
            , test "said once beside a name, and only of one who is" <|
                \_ -> Person.spoken (maya Nothing True) |> Query.fromHtml |> Query.has [ text ", online" ]
            , test "not at the head of a message: the thread reads out what is added to it" <|
                \_ ->
                    PersonCard.buttonView { open = False, from = "av-person-1", person = maya Nothing True }
                        |> Query.fromHtml
                        |> Expect.all [ Query.has [ class "av-av-dot" ], Query.hasNot [ text "online" ] ]
            , test "and nothing said of one who is away" <|
                \_ -> Person.spoken (maya Nothing False) |> Expect.equal (Person.spoken (maya (Just "/p/1") False))
            ]
        ]


maya : Maybe String -> Bool -> Person.Shown
maya src online =
    { id = "u-1", name = "maya", src = src, online = online }
