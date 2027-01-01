module DataSources.DbMiner.SqlEscapeTest exposing (..)

import DataSources.DbMiner.QueryMariaDB as QueryMariaDB
import DataSources.DbMiner.QueryMongoDB as QueryMongoDB
import DataSources.DbMiner.QueryMySQL as QueryMySQL
import DataSources.DbMiner.QueryOracle as QueryOracle
import DataSources.DbMiner.QueryPostgreSQL as QueryPostgreSQL
import DataSources.DbMiner.QuerySQLServer as QuerySQLServer
import Expect
import Libs.Nel as Nel exposing (Nel)
import Models.DbValue exposing (DbValue(..))
import Models.Project.RowPrimaryKey exposing (RowPrimaryKey)
import Test exposing (Test, describe, test)


suite : Test
suite =
    describe "SqlEscape"
        [ test "PostgreSQL" (\_ -> QueryPostgreSQL.findRow ( "a\"b", "c" ) (key "d\"e" "O'Brien\\") |> Expect.equal "SELECT *\nFROM \"a\"\"b\".\"c\"\nWHERE \"d\"\"e\"='O''Brien\\'\nLIMIT 1;\n")
        , test "MySQL" (\_ -> QueryMySQL.findRow ( "a`b", "c" ) (key "d`e" "O'Brien\\") |> Expect.equal "SELECT *\nFROM `a``b`.`c`\nWHERE `d``e`='O''Brien\\\\'\nLIMIT 1;\n")
        , test "MariaDB" (\_ -> QueryMariaDB.findRow ( "a`b", "c" ) (key "d`e" "O'Brien\\") |> Expect.equal "SELECT *\nFROM `a``b`.`c`\nWHERE `d``e`='O''Brien\\\\'\nLIMIT 1;\n")
        , test "SQL Server" (\_ -> QuerySQLServer.findRow ( "a]b", "c" ) (key "d]e" "O'Brien\\") |> Expect.equal "SELECT TOP 1 *\nFROM [a]]b].[c]\nWHERE [d]]e]='O''Brien\\';\n")
        , test "Oracle" (\_ -> QueryOracle.findRow ( "a\"b", "c" ) (key "d\"e" "O'Brien\\") |> Expect.equal "SELECT *\nFROM \"a\"\"b\".\"c\"\nWHERE \"d\"\"e\"='O''Brien\\'\nFETCH FIRST 1 ROW ONLY;\n")
        , test "MongoDB" (\_ -> QueryMongoDB.findRow ( "db", "users" ) (key "name" "a\"b") |> Expect.equal "db('db').users.find({\"name\": \"a\\\"b\"}).limit(1);")
        ]


key : String -> String -> RowPrimaryKey
key column value =
    Nel { column = Nel column [], value = DbString value } []
