module DataSources.DbMiner.SqlEscape exposing (backticks, backticksBackslash, brackets, doubleQuotes, jsonString, string, stringBackslash, whenNeeded)

{-| Names and values can contain quotes, they have to be escaped to not change the query.
They come from the database or from projects shared by others.
-}

import Json.Encode as Encode
import Libs.Regex as Regex


{-| String literal, for databases where backslash is a regular character: PostgreSQL, SQL Server, Oracle...
-}
string : String -> String
string value =
    "'" ++ (value |> String.replace "'" "''") ++ "'"


{-| String literal, for databases where backslash is an escape character: MySQL, MariaDB, Couchbase...
-}
stringBackslash : String -> String
stringBackslash value =
    value |> String.replace "\\" "\\\\" |> string


{-| Identifier for PostgreSQL, Oracle & Snowflake
-}
doubleQuotes : String -> String
doubleQuotes name =
    "\"" ++ (name |> String.replace "\"" "\"\"") ++ "\""


{-| Identifier for MySQL, MariaDB & Couchbase
-}
backticks : String -> String
backticks name =
    "`" ++ (name |> String.replace "`" "``") ++ "`"


{-| Identifier for BigQuery
-}
backticksBackslash : String -> String
backticksBackslash name =
    "`" ++ (name |> String.replace "\\" "\\\\" |> String.replace "`" "\\`") ++ "`"


{-| Identifier for SQL Server
-}
brackets : String -> String
brackets name =
    "[" ++ (name |> String.replace "]" "]]") ++ "]"


{-| String in a JSON document, for MongoDB
-}
jsonString : String -> String
jsonString value =
    value |> Encode.string |> Encode.encode 0


{-| Keep regular identifiers as is, for a better readability
-}
whenNeeded : (String -> String) -> String -> String
whenNeeded escape name =
    if name |> Regex.match "^[a-zA-Z_][a-zA-Z0-9_$]*$" then
        name

    else
        escape name
