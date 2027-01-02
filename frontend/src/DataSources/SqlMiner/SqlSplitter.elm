module DataSources.SqlMiner.SqlSplitter exposing (isRoutine, splitStatements)

{-| Group the lines of an SQL file into statements, in two steps:

  - `readLines` reads the file from top to bottom to remove the comments and to know what is inside a string or a function body
  - `groupLines` cuts after each line ending with a `;`, or before a line which can only start a new statement if the `;` is missing

-}

import DataSources.Helpers exposing (SourceLine)
import DataSources.SqlMiner.Utils.Types exposing (SqlStatement)
import Regex exposing (Regex)



-- READ LINES


type Element
    = Code CodeLine
    | Gap -- one or several lines were removed (blank or commented)
    | Separator -- the current statement can't continue after this


type alias CodeLine =
    { line : SourceLine -- without comments
    , code : String -- same as the line, but with empty strings and quoted names
    , end : End
    }


type End
    = NoEnd
    | Semicolon
    | CustomDelimiter


type Mode
    = InCode
    | InString String -- the opening quote
    | InDollar String
    | InComment
    | InCopy


type alias Scan =
    { text : String, code : String, mode : Mode, orphanQuote : Bool }


splitStatements : List SourceLine -> List SqlStatement
splitStatements lines =
    readLines ";" InCode lines [] |> groupLines


{-| `elements` are in reverse order
-}
readLines : String -> Mode -> List SourceLine -> List Element -> List Element
readLines delimiter mode lines elements =
    case lines of
        [] ->
            List.reverse elements

        line :: next ->
            if mode == InCopy then
                readLines delimiter (isCopyEnd line |> cond InCode InCopy) next elements

            else if mode == InCode && (line.text |> String.trimLeft |> String.startsWith "#") then
                readLines delimiter mode next (Gap :: elements)

            else if mode == InCode && Regex.contains psqlCommandRegex line.text then
                readLines delimiter mode next (Separator :: elements)

            else
                case ( mode, line.text |> Regex.find delimiterRegex |> List.concatMap .submatches ) of
                    ( InCode, (Just newDelimiter) :: _ ) ->
                        readLines newDelimiter mode next (Separator :: elements)

                    _ ->
                        let
                            scan : Scan
                            scan =
                                scanLine delimiter next mode line.text

                            addCode : String -> End -> List Element
                            addCode text end =
                                Code { line = { line | text = text }, code = scan.code, end = end } :: elements
                        in
                        if scan.text |> String.trim |> String.isEmpty then
                            readLines delimiter scan.mode next (Gap :: elements)

                        else if Regex.contains batchRegex scan.code then
                            readLines delimiter scan.mode next (Separator :: elements)

                        else if Regex.contains copyRegex scan.code && List.any isCopyEnd next then
                            readLines delimiter InCopy next (addCode scan.text Semicolon)

                        else if delimiter /= ";" && (scan.code |> String.endsWith delimiter) then
                            case scan.text |> String.dropRight (String.length delimiter) |> String.trimRight of
                                "" ->
                                    readLines delimiter scan.mode next (Separator :: elements)

                                text ->
                                    readLines delimiter scan.mode next (addCode text CustomDelimiter)

                        else if scan.code |> String.endsWith ";" then
                            -- also with a custom delimiter, in case it is never reset
                            readLines delimiter scan.mode next (addCode scan.text Semicolon)

                        else
                            readLines delimiter scan.mode next (addCode scan.text NoEnd)


{-| A quote can be escaped with a backslash (`'it\'s'`) but a string can also end with one (`'C:\'`), depending on the database.
So guess from the next character, and use the other option when it leaves an orphan quote.
-}
scanLine : String -> List SourceLine -> Mode -> String -> Scan
scanLine delimiter next mode line =
    let
        scanWith : Regex -> Scan
        scanWith tokenRegex =
            scanText tokenRegex delimiter next line { text = "", code = "", mode = mode, orphanQuote = False }
    in
    if line |> String.contains "\\'" then
        let
            ( first, second ) =
                if Regex.contains escapedQuoteRegex line then
                    ( scanWith backslashTokenRegex, scanWith standardTokenRegex )

                else
                    ( scanWith standardTokenRegex, scanWith backslashTokenRegex )
        in
        (first.orphanQuote && not second.orphanQuote) |> cond second first

    else
        scanWith standardTokenRegex


{-| Direct recursive calls (no pipe), so Elm compiles them to a loop: a line can have many tokens.
-}
scanText : Regex -> String -> List SourceLine -> String -> Scan -> Scan
scanText tokenRegex delimiter next text scan =
    case scan.mode of
        InCode ->
            case text |> Regex.findAtMost 1 tokenRegex |> List.head of
                Nothing ->
                    (scan |> add text text) |> trimRight

                Just token ->
                    let
                        before : String
                        before =
                            text |> String.left token.index

                        after : String
                        after =
                            text |> String.dropLeft (token.index + String.length token.match)

                        comment : String
                        comment =
                            token.match |> String.trimLeft
                    in
                    if comment |> String.startsWith "--" then
                        (scan |> add before before) |> trimRight

                    else if (comment |> String.startsWith ",") || (comment |> String.startsWith ";") then
                        scan |> add (before ++ String.left 1 comment) (before ++ String.left 1 comment)

                    else if comment |> String.startsWith "/*" then
                        if String.length comment >= 4 && (comment |> String.trimRight |> String.endsWith "*/") then
                            scanText tokenRegex delimiter next after (scan |> add (before ++ " ") (before ++ " "))

                        else if next |> List.any (.text >> String.contains "*/") then
                            (scan |> add before before |> setMode InComment) |> trimRight

                        else
                            scanText tokenRegex delimiter next after (scan |> add (before ++ token.match) (before ++ token.match))

                    else if token.match == "'" || token.match == "\"" then
                        if not (before |> String.contains " #") && (next |> closesString token.match) then
                            { scan | text = scan.text ++ text, code = scan.code ++ before ++ "''", mode = InString token.match, orphanQuote = True }

                        else
                            scanText tokenRegex delimiter next after ({ scan | orphanQuote = True } |> add (before ++ token.match) (before ++ token.match))

                    else if (token.match |> String.startsWith "$") && not (delimiter |> String.contains "$") && ((after |> String.contains token.match) || (next |> List.any (.text >> String.contains token.match))) then
                        scanText tokenRegex delimiter next after (scan |> add (before ++ token.match) (before ++ "''") |> setMode (InDollar token.match))

                    else if [ "'", "\"", "`", "[" ] |> List.any (\quote -> token.match |> String.startsWith quote) then
                        scanText tokenRegex delimiter next after (scan |> add (before ++ token.match) (before ++ "''"))

                    else
                        scanText tokenRegex delimiter next after (scan |> add (before ++ token.match) (before ++ token.match))

        InString quote ->
            case text |> stringEnd quote of
                Just end ->
                    scanText tokenRegex delimiter next (text |> String.dropLeft end) (scan |> add (text |> String.left end) "''" |> setMode InCode)

                Nothing ->
                    scan |> add text "''"

        InDollar tag ->
            case text |> String.indexes tag of
                index :: _ ->
                    let
                        end : Int
                        end =
                            index + String.length tag
                    in
                    scanText tokenRegex delimiter next (text |> String.dropLeft end) (scan |> add (text |> String.left end) "''" |> setMode InCode)

                [] ->
                    scan |> add text "''"

        InComment ->
            case text |> String.indexes "*/" of
                index :: _ ->
                    scanText tokenRegex delimiter next (text |> String.dropLeft (index + 2)) (scan |> setMode InCode)

                [] ->
                    scan

        InCopy ->
            scan


add : String -> String -> Scan -> Scan
add text code scan =
    { scan | text = scan.text ++ text, code = scan.code ++ code }


setMode : Mode -> Scan -> Scan
setMode mode scan =
    { scan | mode = mode }


trimRight : Scan -> Scan
trimRight scan =
    { scan | text = scan.text |> String.trimRight, code = scan.code |> String.trimRight }


{-| Check the next quote is a closing one, otherwise the current quote is an orphan and should not hide the following statements.
-}
closesString : String -> List SourceLine -> Bool
closesString quote lines =
    case lines of
        [] ->
            False

        line :: next ->
            if line.text |> String.contains quote then
                case line.text |> stringEnd quote of
                    Just _ ->
                        True

                    Nothing ->
                        -- only escaped quotes: still in the string
                        if line.text |> String.replace (quote ++ quote) "" |> String.replace ("\\" ++ quote) "" |> String.contains quote then
                            False

                        else
                            closesString quote next

            else
                closesString quote next


stringEnd : String -> String -> Maybe Int
stringEnd quote text =
    (if quote == "'" then
        [ standardStringEndRegex, backslashStringEndRegex ]

     else
        [ doubleQuoteEndRegex ]
    )
        |> List.concatMap (\regex -> text |> Regex.findAtMost 1 regex)
        |> List.head
        |> Maybe.map (.match >> String.length)


isCopyEnd : SourceLine -> Bool
isCopyEnd line =
    String.trim line.text == "\\."



-- GROUP LINES


type alias Group =
    { lines : List SourceLine -- in reverse order
    , routine : Bool
    , depth : Int -- nested BEGIN and CASE, only for routines
    , gap : Bool
    }


groupLines : List Element -> List SqlStatement
groupLines elements =
    elements
        |> List.foldl groupLine ( emptyGroup, [] )
        |> endStatement
        |> Tuple.second
        |> List.reverse


groupLine : Element -> ( Group, List SqlStatement ) -> ( Group, List SqlStatement )
groupLine element ( group, statements ) =
    case element of
        Separator ->
            ( group, statements ) |> endStatement

        Gap ->
            ( { group | gap = True }, statements )

        Code line ->
            if List.isEmpty group.lines then
                if Regex.contains onlySemicolonsRegex line.code then
                    ( group, statements )

                else
                    ( { emptyGroup | routine = (line.code |> isRoutine) || (Regex.contains blockRegex line.code && nesting line.code > 0) }, statements ) |> addLine line

            else if line |> startsStatement group then
                ( group, statements ) |> endStatement |> groupLine element

            else
                ( group, statements ) |> addLine line


addLine : CodeLine -> ( Group, List SqlStatement ) -> ( Group, List SqlStatement )
addLine line ( group, statements ) =
    let
        depth : Int
        depth =
            if group.routine then
                max 0 (group.depth + nesting line.code)

            else
                0

        newGroup : Group
        newGroup =
            { group | lines = line.line :: group.lines, depth = depth, gap = False }
    in
    if line.end == CustomDelimiter || (line.end == Semicolon && depth == 0) then
        ( newGroup, statements ) |> endStatement

    else
        ( newGroup, statements )


{-| Add the missing `;`, as parsers expect it.
-}
endStatement : ( Group, List SqlStatement ) -> ( Group, List SqlStatement )
endStatement ( group, statements ) =
    case group.lines of
        [] ->
            ( emptyGroup, statements )

        last :: previous ->
            let
                end : SourceLine
                end =
                    if last.text |> String.endsWith ";" then
                        last

                    else
                        { last | text = last.text ++ ";" }
            in
            case (end :: previous) |> List.reverse of
                head :: tail ->
                    ( emptyGroup, { head = head, tail = tail } :: statements )

                [] ->
                    ( emptyGroup, statements )


emptyGroup : Group
emptyGroup =
    { lines = [], routine = False, depth = 0, gap = False }


{-| Should the line start a new statement when the current one is not ended?
-}
startsStatement : Group -> CodeLine -> Bool
startsStatement group line =
    let
        previous : String
        previous =
            group.lines |> List.head |> Maybe.map .text |> Maybe.withDefault ""
    in
    if group.routine then
        -- in case the end is not found, indented lines are more likely in the body
        group.gap && not (line.code |> String.startsWith " ") && not (line.code |> String.startsWith "\t") && Regex.contains definitionStartRegex line.code

    else if (previous |> String.endsWith ",") || (previous |> String.endsWith "(") then
        group.gap && Regex.contains tableStartRegex line.code

    else
        Regex.contains tableStartRegex line.code || (group.gap && (Regex.contains definitionStartRegex line.code || Regex.contains otherStartRegex line.code))


nesting : String -> Int
nesting code =
    code
        -- parameters can have any name, and a block is never inside parenthesis
        |> Regex.replace parenthesisRegex (\_ -> "()")
        |> Regex.find nestingRegex
        |> List.map
            (\{ submatches } ->
                case submatches |> List.filterMap identity |> List.head |> Maybe.map String.toUpper of
                    Just "BEGIN" ->
                        1

                    Just "CASE" ->
                        1

                    Just "END" ->
                        -1

                    _ ->
                        0
            )
        |> List.sum


isRoutine : String -> Bool
isRoutine code =
    Regex.contains routineRegex code


cond : a -> a -> Bool -> a
cond yes no predicate =
    if predicate then
        yes

    else
        no



-- REGEXES, built once as they are used on every line


regexI : String -> Regex
regexI regex =
    Regex.fromStringWith { caseInsensitive = True, multiline = False } regex |> Maybe.withDefault Regex.never


{-| strings (or orphan quotes), identifiers, comments (`#` only after `,` or `;`, as it can be an operator) and dollar quotes (but not identifiers with dollars like `sys$log`)
-}
tokens : String -> Regex
tokens string =
    regexI (string ++ "|'|\"[^\"]*\"|\"|`[^`]*`|\\[[a-z_][^\\]\\['\"]*]|--.*$|[,;]\\s*#\\s.*$|\\s*/\\*.*?\\*/\\s*|/\\*|[a-z0-9_\\u0080-\\uffff]\\$[a-z0-9_$]*|\\$(?:[a-z_][a-z0-9_]*)?\\$")


standardTokenRegex : Regex
standardTokenRegex =
    tokens "'[^']*(?:''[^']*)*'(?!')"


backslashTokenRegex : Regex
backslashTokenRegex =
    tokens "'[^'\\\\]*(?:(?:\\\\.|'')[^'\\\\]*)*'(?!')"


escapedQuoteRegex : Regex
escapedQuoteRegex =
    regexI "\\\\'(?![\\s;,):|\\]]|$)"


standardStringEndRegex : Regex
standardStringEndRegex =
    regexI "^[^']*(?:''[^']*)*'(?=[\\s;,):|\\]=<>!+*]|$)"


backslashStringEndRegex : Regex
backslashStringEndRegex =
    regexI "^[^'\\\\]*(?:(?:\\\\.|'')[^'\\\\]*)*'(?=[\\s;,):|\\]=<>!+*]|$)"


doubleQuoteEndRegex : Regex
doubleQuoteEndRegex =
    regexI "^[^\"]*(?:\"\"[^\"]*)*\"(?=[\\s;,)]|$)"


psqlCommandRegex : Regex
psqlCommandRegex =
    regexI "^\\s*\\\\[a-z!?]"


delimiterRegex : Regex
delimiterRegex =
    -- only symbols, as it can also be a column: `delimiter text,`
    regexI "^\\s*DELIMITER\\s+([;$/|@!#%&~^?*+:\\\\]+)\\s*$"


copyRegex : Regex
copyRegex =
    regexI "^\\s*COPY\\s.*\\sFROM\\s+STDIN\\b.*;$"


batchRegex : Regex
batchRegex =
    -- case sensitive to avoid column names
    Regex.fromString "^\\s*(?:(?:GO|USE)(?:\\s|;|$)|(?:go|/)\\s*;?$)" |> Maybe.withDefault Regex.never


onlySemicolonsRegex : Regex
onlySemicolonsRegex =
    regexI "^[\\s;]*$"


tableStartRegex : Regex
tableStartRegex =
    regexI "^\\s*(?:CREATE\\s+(?:[A-Z]+\\s+){0,3}(?:TABLE|VIEW|INDEX|TYPE)|(?:ALTER|DROP)\\s+TABLE|COMMENT\\s+ON\\s+(?:TABLE|COLUMN))(?:\\s|$)"


definitionStartRegex : Regex
definitionStartRegex =
    regexI "^\\s*(?:CREATE|ALTER(?!\\s+COLUMN)|COMMENT\\s+ON)\\s"


otherStartRegex : Regex
otherStartRegex =
    regexI "^\\s*(?:INSERT\\s+(?:OR\\s+[A-Z]+\\s+|IGNORE\\s+)?INTO|DROP\\s+(?:VIEW|INDEX|SCHEMA|DATABASE|TYPE|FUNCTION|PROCEDURE|TRIGGER|SEQUENCE)|GRANT|REVOKE)\\s"


routineRegex : Regex
routineRegex =
    regexI "^\\s*(?:CREATE|ALTER)(?:\\s+OR\\s+(?:REPLACE|ALTER))?(?:\\s+(?:NON)?EDITIONABLE)?(?:\\s+DEFINER\\s*=\\s*\\S+)?(?:\\s+(?:AGGREGATE|CONSTRAINT|EVENT|TEMP|TEMPORARY))?\\s+(?:FUNCTION|PROCEDURE|PROC|TRIGGER|EVENT)(?:\\s|$)"


blockRegex : Regex
blockRegex =
    regexI "^\\s*BEGIN(?![\\w$])"


parenthesisRegex : Regex
parenthesisRegex =
    regexI "\\((?:[^()]|\\([^()]*\\))*\\)"


nestingRegex : Regex
nestingRegex =
    regexI "(?:^|[^\\w\\u0080-\\uffff$#@.`\"\\[])(?:END\\s+(?:IF|LOOP|WHILE|REPEAT|FOR)|BEGIN\\s*(?:;|TRAN|TRANSACTION|WORK|IMMEDIATE|EXCLUSIVE|DEFERRED|ISOLATION|READ)|(END)\\s+CASE|(BEGIN|CASE|END))(?![\\w\\u0080-\\uffff$#@`\"\\]])"
