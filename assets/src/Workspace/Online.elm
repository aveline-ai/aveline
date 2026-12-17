module Workspace.Online exposing (Line, Online, decoder, heard, is, start)

{-| Who is online, as the workspace's page has heard it (docs/client.md, "Who
is online"; the server's `Aveline.Online`). Pure: data in, data out.

The lobby tells all of it as it is joined, and then who came and who went,
in order; so nothing of it is read, and no read can be late for it. A line
that is not the whole (a server that has just begun does not know yet who is
away) takes nobody's dot from them.

-}

import Json.Decode as D
import Set exposing (Set)


type Online
    = Online { on : Set String, known : Bool }


type alias Line =
    { on : List String, off : List String, whole : Bool }


start : Online
start =
    Online { on = Set.empty, known = False }


heard : Line -> Online -> Online
heard line (Online was) =
    if line.whole then
        Online { on = Set.fromList line.on, known = True }

    else
        Online { was | on = Set.diff (Set.union was.on (Set.fromList line.on)) (Set.fromList line.off) }


{-| Whether the account is online; Nothing until it is known.
-}
is : String -> Online -> Maybe Bool
is id (Online now) =
    if Set.member id now.on then
        Just True

    else if now.known then
        Just False

    else
        Nothing


decoder : D.Decoder Line
decoder =
    D.map3 Line
        (D.field "on" (D.list D.string))
        (D.field "off" (D.list D.string))
        (D.field "whole" D.bool)
