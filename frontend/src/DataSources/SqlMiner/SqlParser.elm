module DataSources.SqlMiner.SqlParser exposing (Command(..), buildStatements, parse, parseCommand, splitLines)

import DataSources.Helpers exposing (SourceLine)
import DataSources.SqlMiner.Parsers.AlterTable exposing (TableUpdate, parseAlterTable)
import DataSources.SqlMiner.Parsers.Comment exposing (CommentOnColumn, CommentOnConstraint, CommentOnTable, parseColumnComment, parseColumnConstraint, parseTableComment)
import DataSources.SqlMiner.Parsers.CreateIndex exposing (ParsedIndex, parseCreateIndex)
import DataSources.SqlMiner.Parsers.CreateTable exposing (ParsedTable, parseCreateTable)
import DataSources.SqlMiner.Parsers.CreateType exposing (ParsedType, parseCreateType)
import DataSources.SqlMiner.Parsers.CreateUnique exposing (ParsedUnique, parseCreateUniqueIndex)
import DataSources.SqlMiner.Parsers.CreateView exposing (ParsedView, parseView)
import DataSources.SqlMiner.SqlSplitter as SqlSplitter
import DataSources.SqlMiner.Utils.Helpers exposing (buildRawSql)
import DataSources.SqlMiner.Utils.Types exposing (ParseError, RawSql, SqlStatement)
import Libs.Regex as Regex
import Libs.Result as Result


type Command
    = CreateTable ParsedTable
    | CreateView ParsedView
    | AlterTable TableUpdate
    | CreateIndex ParsedIndex
    | CreateUnique ParsedUnique
    | TableComment CommentOnTable
    | ColumnComment CommentOnColumn
    | ConstraintComment CommentOnConstraint
    | CreateType ParsedType
    | Ignored SqlStatement


parse : RawSql -> ( List ParseError, List Command )
parse input =
    input
        |> splitLines
        |> buildStatements
        |> List.foldr
            (\statement ( errors, commands ) ->
                statement
                    |> parseCommand
                    |> Result.fold (\errs -> ( errs ++ errors, commands )) (\command -> ( errors, command :: commands ))
            )
            ( [], [] )


splitLines : RawSql -> List SourceLine
splitLines input =
    input
        |> String.replace "\u{000D}\n" "\n"
        |> String.replace "\u{000D}" "\n"
        |> String.split "\n"
        |> List.indexedMap (\i line -> { index = i, text = line })


buildStatements : List SourceLine -> List SqlStatement
buildStatements lines =
    lines |> SqlSplitter.splitStatements


parseCommand : SqlStatement -> Result (List ParseError) Command
parseCommand statement =
    let
        firstLine : String
        firstLine =
            statement.head.text |> String.trim |> String.toUpper
    in
    if firstLine |> startsWith "CREATE( UNLOGGED| FOREIGN)? TABLE" then
        statement |> parseCreateTable |> Result.map CreateTable

    else if firstLine |> startsWith "ALTER( UNLOGGED| FOREIGN)? TABLE" then
        statement |> parseAlterTable |> Result.map AlterTable

    else if firstLine |> startsWith "CREATE( OR REPLACE)?( MATERIALIZED)? VIEW" then
        statement |> parseView |> Result.map CreateView

    else if firstLine |> startsWith "COMMENT ON (TABLE|VIEW|MATERIALIZED VIEW)" then
        statement |> parseTableComment |> Result.map TableComment

    else if firstLine |> startsWith "COMMENT ON COLUMN" then
        statement |> parseColumnComment |> Result.map ColumnComment

    else if firstLine |> startsWith "CREATE INDEX" then
        statement |> parseCreateIndex |> Result.map CreateIndex

    else if firstLine |> startsWith "CREATE UNIQUE INDEX" then
        statement |> parseCreateUniqueIndex |> Result.map CreateUnique

    else if firstLine |> startsWith "COMMENT ON CONSTRAINT" then
        statement |> parseColumnConstraint |> Result.map ConstraintComment

    else if firstLine |> startsWith "CREATE TYPE" then
        statement |> parseCreateType |> Result.map CreateType

    else if firstLine |> startsWith "SELECT" then
        Ok (Ignored statement)

    else if firstLine |> startsWith "INSERT( OR [A-Z]+| IGNORE)? INTO" then
        Ok (Ignored statement)

    else if firstLine |> startsWith "(CREATE|ALTER|COMMENT ON) DOMAIN" then
        Ok (Ignored statement)

    else if firstLine |> startsWith "(CREATE|ALTER|DROP|COMMENT ON) DATABASE" then
        Ok (Ignored statement)

    else if firstLine |> startsWith "(CREATE|ALTER|DROP|COMMENT ON) SCHEMA" then
        Ok (Ignored statement)

    else if firstLine |> startsWith "DROP TABLE" then
        Ok (Ignored statement)

    else if firstLine |> String.startsWith "ALTER COLUMN " then
        Ok (Ignored statement)

    else if firstLine |> startsWith "(ALTER|COMMENT ON) INDEX" then
        Ok (Ignored statement)

    else if firstLine |> startsWith "(ALTER|DROP|COMMENT ON) TYPE" then
        Ok (Ignored statement)

    else if firstLine |> startsWith "ALTER( MATERIALIZED)? VIEW .* OWNER TO" then
        Ok (Ignored statement)

    else if firstLine |> SqlSplitter.isRoutine then
        Ok (Ignored statement)

    else if firstLine |> startsWith "COMMENT ON (FUNCTION|PROCEDURE|AGGREGATE|TRIGGER|EVENT TRIGGER)" then
        Ok (Ignored statement)

    else if firstLine |> startsWith "(CREATE|ALTER) OPERATOR" then
        Ok (Ignored statement)

    else if firstLine |> startsWith "(CREATE|COMMENT ON) EXTENSION" then
        Ok (Ignored statement)

    else if firstLine |> startsWith "(CREATE|ALTER) TEXT SEARCH CONFIGURATION" then
        Ok (Ignored statement)

    else if firstLine |> startsWith "(CREATE|ALTER|COMMENT ON) SEQUENCE" then
        Ok (Ignored statement)

    else if firstLine |> startsWith "(CREATE|ALTER) AGGREGATE" then
        Ok (Ignored statement)

    else if firstLine |> startsWith "CREATE RULE" then
        Ok (Ignored statement)

    else if firstLine |> startsWith "(CREATE|COMMENT ON) POLICY" then
        Ok (Ignored statement)

    else if firstLine |> startsWith "(CREATE|ALTER|DROP) PUBLICATION" then
        Ok (Ignored statement)

    else if firstLine |> startsWith "(CREATE|ALTER) STATISTICS" then
        Ok (Ignored statement)

    else if firstLine |> startsWith "COPY" then
        Ok (Ignored statement)

    else if firstLine |> startsWith "(CREATE|ALTER|COMMENT ON) TEXT SEARCH (PARSER|TEMPLATE|DICTIONARY|CONFIGURATION)" then
        Ok (Ignored statement)

    else if firstLine |> startsWith "LOCK TABLES" then
        Ok (Ignored statement)

    else if firstLine |> String.startsWith "UNLOCK TABLES;" then
        Ok (Ignored statement)

    else if firstLine |> startsWith "GRANT" then
        Ok (Ignored statement)

    else if firstLine |> startsWith "REVOKE" then
        Ok (Ignored statement)

    else if firstLine |> startsWith "ALTER DEFAULT PRIVILEGES" then
        Ok (Ignored statement)

    else if firstLine |> startsWith "START TRANSACTION" then
        Ok (Ignored statement)

    else if firstLine |> startsWith "USE" then
        Ok (Ignored statement)

    else if firstLine |> startsWith "PRAGMA" then
        Ok (Ignored statement)

    else if firstLine |> startsWith "BEGIN" then
        Ok (Ignored statement)

    else if firstLine |> startsWith "END" then
        Ok (Ignored statement)

    else if firstLine |> startsWith "COMMIT" then
        Ok (Ignored statement)

    else if firstLine |> startsWith "DECLARE" then
        Ok (Ignored statement)

    else if firstLine |> startsWith "DELIMITER" then
        Ok (Ignored statement)

    else if firstLine |> startsWith "SET" then
        Ok (Ignored statement)

    else if firstLine |> startsWith "GO" then
        Ok (Ignored statement)

    else if firstLine |> startsWith "$$" then
        Ok (Ignored statement)

    else
        Err [ "Statement not handled: '" ++ buildRawSql statement ++ "'" ]


startsWith : String -> String -> Bool
startsWith token text =
    text |> Regex.matchI ("^" ++ token ++ "( |;|$)")
