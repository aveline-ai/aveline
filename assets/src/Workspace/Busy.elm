module Workspace.Busy exposing (again, most, waitMs)

{-| A send the server was too busy to read. Pure: data in, data out.

An upload takes one of the node's few upload slots, two for an account,
and an account's agents take theirs from the same two (docs/api.md,
`429 upload_busy`): a person's picture can meet their own agents'
uploads. The refusal says to try again in a moment, so the page does,
by itself, a few times, before it says so and offers Retry.

-}


{-| How many times a send goes again by itself.
-}
most : Int
most =
    3


{-| How long before it goes again: the two seconds the refusal names
(`retry_after_s`).
-}
waitMs : Float
waitMs =
    2000


{-| Whether a send refused with `code`, having gone again by itself
`tries` times already, goes again: after how many milliseconds.
-}
again : { code : String, tries : Int } -> Maybe Float
again { code, tries } =
    if code == "upload_busy" && tries < most then
        Just waitMs

    else
        Nothing
