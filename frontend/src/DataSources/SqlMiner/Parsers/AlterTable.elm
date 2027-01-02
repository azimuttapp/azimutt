module DataSources.SqlMiner.Parsers.AlterTable exposing (CheckInner, ColumnUpdate(..), ForeignKeyInner, PrimaryKeyInner, SqlUser, TableConstraint(..), TableUpdate(..), UniqueInner, parseAlterTable, parseAlterTableAddConstraint, parseAlterTableAddConstraintForeignKey, parseAlterTableColumnDefault)

import DataSources.SqlMiner.Utils.Helpers exposing (buildColumnName, buildColumnValue, buildConstraintName, buildGenerated, buildRawSql, buildSchemaName, buildSqlLine, buildTableName, parseIndexDefinition, sqlTriggers)
import DataSources.SqlMiner.Utils.Types exposing (ParseError, RawSql, SqlColumnName, SqlColumnValue, SqlConstraintName, SqlForeignKeyRef, SqlPredicate, SqlSchemaName, SqlStatement, SqlTableName)
import Libs.List as List
import Libs.Maybe as Maybe
import Libs.Nel as Nel exposing (Nel)
import Libs.Regex as Regex


type TableUpdate
    = AddTableConstraint (Maybe SqlSchemaName) SqlTableName TableConstraint
    | AlterColumn (Maybe SqlSchemaName) SqlTableName ColumnUpdate
    | DropColumn (Maybe SqlSchemaName) SqlTableName SqlColumnName
    | AddTableOwner (Maybe SqlSchemaName) SqlTableName SqlUser
    | AttachPartition (Maybe SqlSchemaName) SqlTableName
    | DropConstraint (Maybe SqlSchemaName) SqlTableName SqlConstraintName
    | IgnoredCommand String


type TableConstraint
    = ParsedPrimaryKey (Maybe SqlConstraintName) PrimaryKeyInner
    | ParsedForeignKey (Maybe SqlConstraintName) (Nel ForeignKeyInner)
    | ParsedUnique SqlConstraintName UniqueInner
    | ParsedCheck SqlConstraintName CheckInner
    | IgnoredConstraint String


type alias PrimaryKeyInner =
    Nel SqlColumnName


type alias ForeignKeyInner =
    { column : SqlColumnName, ref : SqlForeignKeyRef }


type alias UniqueInner =
    { columns : Nel SqlColumnName, definition : String }


type alias CheckInner =
    { columns : List SqlColumnName, predicate : SqlPredicate }


type ColumnUpdate
    = ColumnDefault SqlColumnName SqlColumnValue
    | ColumnStatistics SqlColumnName Int


type alias SqlUser =
    String


parseAlterTable : SqlStatement -> Result (List ParseError) TableUpdate
parseAlterTable statement =
    case statement |> buildSqlLine |> Regex.matches "^ALTER(?:\\s+(?:UNLOGGED|FOREIGN))? TABLE(?:\\s+ONLY)?(?:\\s+IF EXISTS)?\\s+(?:(?<schema>[^ .]+)\\.\\s*)?(?<table>[^ .]+)\\s+(?:WITH\\s+CHECK\\s+)?(?<command>.*);$" of
        schema :: (Just table) :: (Just command) :: [] ->
            -- TODO: manage multiple commands, ex: "ADD PRIMARY KEY (`id`), ADD KEY `IDX_ABC` (`user_id`), ADD KEY `IDX_DEF` (`event_id`)"
            -- TODO: try to merge "ADD PRIMARY KEY" with "ADD CONSTRAINT" (make CONSTRAINT optional)
            let
                schemaName : Maybe SqlSchemaName
                schemaName =
                    schema |> Maybe.map buildSchemaName

                tableName : SqlTableName
                tableName =
                    table |> buildTableName
            in
            if command |> Regex.matchI "^ADD\\s+PRIMARY\\s+KEY( |$)" then
                parseAlterTableAddConstraintPrimaryKey (command |> String.dropLeft 4) |> Result.map (\r -> AddTableConstraint schemaName tableName (ParsedPrimaryKey Nothing r))

            else if command |> Regex.matchI "^ADD\\s+CONSTRAINT( |$)" then
                parseAlterTableAddConstraint command |> Result.map (AddTableConstraint schemaName tableName)

            else if command |> Regex.matchI "^ADD\\s+FOREIGN\\s+KEY( |$)" then
                command |> String.dropLeft 4 |> parseAlterTableAddConstraintForeignKey |> Result.map (ParsedForeignKey Nothing) |> Result.map (AddTableConstraint schemaName tableName)

            else if command |> Regex.matchI "^ALTER\\s+COLUMN( |$)" then
                parseAlterTableAlterColumn command |> Result.map (AlterColumn schemaName tableName)

            else if command |> Regex.matchI "^ADD\\s+DEFAULT( |$)" then
                parseAlterTableColumnDefault command |> Result.map (AlterColumn schemaName tableName)

            else if command |> Regex.matchI "^DROP\\s+COLUMN( |$)" then
                parseAlterTableDropColumn command |> Result.map (DropColumn schemaName tableName)

            else if command |> Regex.matchI "^OWNER\\s+TO( |$)" then
                parseAlterTableOwnerTo command |> Result.map (AddTableOwner schemaName tableName)

            else if command |> Regex.matchI "^ATTACH\\s+PARTITION( |$)" then
                Ok (AttachPartition schemaName tableName)

            else if command |> Regex.matchI "^DROP\\s+CONSTRAINT( |$)" then
                parseAlterTableDropConstraint command |> Result.map (DropConstraint schemaName tableName)

            else if command |> Regex.matchI "^REPLICA\\s+IDENTITY( |$)" then
                Ok (IgnoredCommand command)

            else if command |> Regex.matchI "^ENABLE\\s+ROW\\s+LEVEL\\s+SECURITY" then
                Ok (IgnoredCommand command)

            else
                Err [ "Alter table command not handled: '" ++ command ++ "'" ]

        _ ->
            Err [ "Can't parse alter table: '" ++ buildRawSql statement ++ "'" ]


parseAlterTableAddConstraint : RawSql -> Result (List ParseError) TableConstraint
parseAlterTableAddConstraint command =
    case command |> Regex.matches ("^ADD\\s+CONSTRAINT\\s+(?<name>[^ ]+)\\s+(?<constraint>.*?)(?:\\s+match simple)?" ++ sqlTriggers ++ "$") of
        (Just name) :: (Just constraint) :: [] ->
            if constraint |> Regex.matchI "^PRIMARY\\s+KEY" then
                parseAlterTableAddConstraintPrimaryKey constraint |> Result.map (ParsedPrimaryKey (Just (name |> buildConstraintName)))

            else if constraint |> Regex.matchI "^FOREIGN\\s+KEY" then
                parseAlterTableAddConstraintForeignKey constraint |> Result.map (ParsedForeignKey (name |> buildConstraintName |> Just))

            else if constraint |> Regex.matchI "^UNIQUE" then
                parseAlterTableAddConstraintUnique constraint |> Result.map (ParsedUnique (name |> buildConstraintName))

            else if constraint |> Regex.matchI "^CHECK" then
                parseAlterTableAddConstraintCheck constraint |> Result.map (ParsedCheck (name |> buildConstraintName))

            else if constraint |> Regex.matchI "^EXCLUDE\\s+USING" then
                Ok (IgnoredConstraint constraint)

            else
                Err [ "Constraint not handled: '" ++ constraint ++ "'" ]

        _ ->
            Err [ "Can't parse add constraint: '" ++ command ++ "'" ]


parseAlterTableAddConstraintPrimaryKey : RawSql -> Result (List ParseError) PrimaryKeyInner
parseAlterTableAddConstraintPrimaryKey constraint =
    case constraint |> Regex.matches "^PRIMARY\\s+KEY(?:\\s+(?:CLUSTERED|NONCLUSTERED))?\\s*\\((?<columns>[^)]+)\\).*$" of
        (Just columns) :: [] ->
            columns |> String.split "," |> List.map buildColumnName |> Nel.fromList |> Result.fromMaybe [ "Primary key can't have empty columns" ]

        _ ->
            Err [ "Can't parse primary key: '" ++ constraint ++ "'" ]


parseAlterTableAddConstraintForeignKey : RawSql -> Result (List ParseError) (Nel ForeignKeyInner)
parseAlterTableAddConstraintForeignKey constraint =
    case constraint |> Regex.matches "^FOREIGN\\s+KEY\\s*\\((?<column>[^)]+)\\)\\s+REFERENCES\\s+(?:(?<schema_b>[^ .]+)\\.)?(?<table_b>[^ .(]+)(?:\\s*\\((?<column_b>[^)]+)\\))?" of
        (Just columns) :: schemaDest :: (Just tableDest) :: columnDest :: [] ->
            buildForeignKeyInner constraint columns schemaDest tableDest columnDest

        _ ->
            case constraint |> Regex.matches "^FOREIGN\\s+KEY\\s*\\((?<column>[^)]+)\\)\\s+REFERENCES\\s+(?:(?<schema_b>[^ .]+)\\.)?(?<table_b>[^ .(]+)(?:\\((?<column_b>[^ .]+)\\))?$" of
                (Just columns) :: schemaDest :: (Just tableDest) :: columnDest :: [] ->
                    buildForeignKeyInner constraint columns schemaDest tableDest columnDest

                _ ->
                    Err [ "Can't parse foreign key: '" ++ constraint ++ "'" ]


buildForeignKeyInner : RawSql -> String -> Maybe String -> String -> Maybe String -> Result (List ParseError) (Nel ForeignKeyInner)
buildForeignKeyInner constraint columnsStr schemaDest tableDest columnsStrDest =
    let
        columns : List String
        columns =
            columnsStr |> String.split ","

        columnsDest : List (Maybe String)
        columnsDest =
            columnsStrDest |> Maybe.mapOrElse (String.split "," >> List.map Just) (Nothing |> List.repeat (columns |> List.length))
    in
    columns
        |> List.zip columnsDest
        |> List.map
            (\( column, columnDest ) ->
                { column = column |> buildColumnName
                , ref = { schema = schemaDest |> Maybe.map buildSchemaName, table = tableDest |> buildTableName, column = columnDest |> Maybe.map buildColumnName }
                }
            )
        |> Nel.fromList
        |> Result.fromMaybe [ "No foreign key column in '" ++ constraint ++ "'" ]


parseAlterTableAddConstraintUnique : RawSql -> Result (List ParseError) UniqueInner
parseAlterTableAddConstraintUnique constraint =
    case constraint |> Regex.matches "^UNIQUE\\s+(?<definition>.+)$" of
        (Just definition) :: [] ->
            parseIndexDefinition definition
                |> Result.andThen (\columns -> columns |> List.map buildColumnName |> Nel.fromList |> Result.fromMaybe [ "Unique index can't have empty columns" ])
                |> Result.map (\columns -> { columns = columns, definition = definition })

        _ ->
            Err [ "Can't parse unique constraint: '" ++ constraint ++ "'" ]


parseAlterTableAddConstraintCheck : RawSql -> Result (List ParseError) CheckInner
parseAlterTableAddConstraintCheck constraint =
    case constraint |> Regex.matches "^CHECK\\s+(?<predicate>.*)$" of
        (Just predicate) :: [] ->
            Ok { columns = [], predicate = predicate }

        _ ->
            Err [ "Can't parse check constraint: '" ++ constraint ++ "'" ]


parseAlterTableAlterColumn : RawSql -> Result (List ParseError) ColumnUpdate
parseAlterTableAlterColumn command =
    case command |> Regex.matches "^ALTER\\s+COLUMN\\s+(?<column>\"[^\"]+\"|`[^`]+`|\\[[^\\]]+]|\\S+)\\s+ADD\\s+(?<generated>GENERATED\\s+(?:ALWAYS|BY\\s+DEFAULT)\\s+AS\\s+IDENTITY(?:\\s*\\([^)]*\\))?)\\s*$" of
        (Just column) :: (Just generated) :: [] ->
            -- same default as in CREATE TABLE
            Ok (ColumnDefault (buildColumnName column) (buildGenerated generated))

        _ ->
            parseAlterTableAlterColumnSet command


parseAlterTableAlterColumnSet : RawSql -> Result (List ParseError) ColumnUpdate
parseAlterTableAlterColumnSet command =
    case command |> Regex.matches "^ALTER\\s+COLUMN\\s+(?<column>[^ .]+)\\s+SET\\s+(?<property>.+)$" of
        (Just column) :: (Just property) :: [] ->
            if property |> Regex.matchI "^DEFAULT" then
                parseAlterTableAlterColumnDefault property |> Result.map (ColumnDefault (buildColumnName column))

            else if property |> Regex.matchI "^STATISTICS" then
                parseAlterTableAlterColumnStatistics property |> Result.map (ColumnStatistics (buildColumnName column))

            else
                Err [ "Column update not handled: '" ++ property ++ "'" ]

        _ ->
            Err [ "Can't parse alter column: '" ++ command ++ "'" ]


parseAlterTableColumnDefault : RawSql -> Result (List ParseError) ColumnUpdate
parseAlterTableColumnDefault command =
    case command |> Regex.matches "^ADD\\s+DEFAULT\\s+(?<value>.*)\\s+FOR\\s+(?<column>[^ .]+)\\s*$" of
        (Just value) :: (Just column) :: [] ->
            Ok (ColumnDefault (buildColumnName column) (buildColumnValue value))

        _ ->
            Err [ "Can't parse add default: '" ++ command ++ "'" ]


parseAlterTableDropColumn : RawSql -> Result (List ParseError) SqlColumnName
parseAlterTableDropColumn command =
    case command |> Regex.matches "^DROP\\s+COLUMN\\s+(?<column>[^ .]+)$" of
        (Just column) :: [] ->
            Ok (buildColumnName column)

        _ ->
            Err [ "Can't parse drop column: '" ++ command ++ "'" ]


parseAlterTableAlterColumnDefault : RawSql -> Result (List ParseError) SqlColumnValue
parseAlterTableAlterColumnDefault property =
    case property |> Regex.matches "^DEFAULT\\s+(?<value>.+)$" of
        (Just value) :: [] ->
            Ok value

        _ ->
            Err [ "Can't parse default value: '" ++ property ++ "'" ]


parseAlterTableAlterColumnStatistics : RawSql -> Result (List ParseError) Int
parseAlterTableAlterColumnStatistics property =
    case property |> Regex.matches "^STATISTICS\\s+(?<value>[0-9]+)$" of
        (Just value) :: [] ->
            String.toInt value |> Result.fromMaybe [ "Statistics value is not a number: '" ++ value ++ "'" ]

        _ ->
            Err [ "Can't parse statistics: '" ++ property ++ "'" ]


parseAlterTableOwnerTo : RawSql -> Result (List ParseError) SqlUser
parseAlterTableOwnerTo command =
    case command |> Regex.matches "^OWNER\\s+TO\\s+(?<user>.+)$" of
        (Just user) :: [] ->
            Ok user

        _ ->
            Err [ "Can't parse alter column: '" ++ command ++ "'" ]


parseAlterTableDropConstraint : RawSql -> Result (List ParseError) SqlConstraintName
parseAlterTableDropConstraint command =
    case command |> Regex.matches "^DROP\\s+CONSTRAINT(?:\\s+IF EXISTS)? (?<name>.+)$" of
        (Just name) :: [] ->
            Ok name

        _ ->
            Err [ "Can't parse drop constraint: '" ++ command ++ "'" ]
