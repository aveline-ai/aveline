module Workspace.Time exposing (ago, clock, date, month, monthNumber, weekday)

{-| The Workspace's time words, shared by the thread and the releases:
"3:15 pm", "Mon", "Nov", and the bell's "2 h ago".
-}

import Time


{-| "3:15 pm", "12:40 am".
-}
clock : Time.Zone -> Int -> String
clock zone at =
    let
        p =
            Time.millisToPosix at

        h =
            Time.toHour zone p

        h12 =
            if modBy 12 h == 0 then
                12

            else
                modBy 12 h
    in
    String.fromInt h12
        ++ ":"
        ++ String.padLeft 2 '0' (String.fromInt (Time.toMinute zone p))
        ++ (if h < 12 then
                " am"

            else
                " pm"
           )


weekday : Time.Weekday -> String
weekday d =
    case d of
        Time.Mon ->
            "Mon"

        Time.Tue ->
            "Tue"

        Time.Wed ->
            "Wed"

        Time.Thu ->
            "Thu"

        Time.Fri ->
            "Fri"

        Time.Sat ->
            "Sat"

        Time.Sun ->
            "Sun"


monthNumber : Time.Month -> Int
monthNumber m =
    case m of
        Time.Jan ->
            1

        Time.Feb ->
            2

        Time.Mar ->
            3

        Time.Apr ->
            4

        Time.May ->
            5

        Time.Jun ->
            6

        Time.Jul ->
            7

        Time.Aug ->
            8

        Time.Sep ->
            9

        Time.Oct ->
            10

        Time.Nov ->
            11

        Time.Dec ->
            12


month : Time.Month -> String
month m =
    case m of
        Time.Jan ->
            "Jan"

        Time.Feb ->
            "Feb"

        Time.Mar ->
            "Mar"

        Time.Apr ->
            "Apr"

        Time.May ->
            "May"

        Time.Jun ->
            "Jun"

        Time.Jul ->
            "Jul"

        Time.Aug ->
            "Aug"

        Time.Sep ->
            "Sep"

        Time.Oct ->
            "Oct"

        Time.Nov ->
            "Nov"

        Time.Dec ->
            "Dec"


{-| A whole date: "5 November 2026".
-}
date : Time.Zone -> Int -> String
date zone at =
    let
        p =
            Time.millisToPosix at

        name =
            case Time.toMonth zone p of
                Time.Jan ->
                    "January"

                Time.Feb ->
                    "February"

                Time.Mar ->
                    "March"

                Time.Apr ->
                    "April"

                Time.May ->
                    "May"

                Time.Jun ->
                    "June"

                Time.Jul ->
                    "July"

                Time.Aug ->
                    "August"

                Time.Sep ->
                    "September"

                Time.Oct ->
                    "October"

                Time.Nov ->
                    "November"

                Time.Dec ->
                    "December"
    in
    String.fromInt (Time.toDay zone p) ++ " " ++ name ++ " " ++ String.fromInt (Time.toYear zone p)


{-| How long ago, in the bell's words: "just now" under a minute, "5 min
ago", "2 h ago", "yesterday", "4 d ago", "3 wk ago". A moment ahead of
`now` (a clock a little off) is "just now".
-}
ago : Int -> Int -> String
ago now at =
    let
        minutes =
            (now - at) // 60000

        hours =
            minutes // 60

        days =
            hours // 24
    in
    if minutes < 1 then
        "just now"

    else if minutes < 60 then
        String.fromInt minutes ++ " min ago"

    else if hours < 24 then
        String.fromInt hours ++ " h ago"

    else if days < 2 then
        "yesterday"

    else if days < 14 then
        String.fromInt days ++ " d ago"

    else
        String.fromInt (days // 7) ++ " wk ago"
