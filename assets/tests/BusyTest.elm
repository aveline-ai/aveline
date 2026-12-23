module BusyTest exposing (suite)

{-| A send refused because the server's upload slots were taken goes
again by itself a few times (`Workspace.Busy`).
-}

import Expect
import Test exposing (Test, describe, test)
import Workspace.Busy as Busy


suite : Test
suite =
    describe "a send the server was too busy to read"
        [ test "goes again after the two seconds the refusal names, three times" <|
            \_ ->
                List.map (\n -> Busy.again { code = "upload_busy", tries = n }) [ 0, 1, 2, 3, 4 ]
                    |> Expect.equal [ Just 2000, Just 2000, Just 2000, Nothing, Nothing ]
        , test "no other refusal does: a person is told at once" <|
            \_ ->
                List.map (\code -> Busy.again { code = code, tries = 0 })
                    [ "rate_limited", "too_large", "too_slow", "validation_failed", "network_error", "" ]
                    |> List.filterMap identity
                    |> Expect.equal []
        ]
