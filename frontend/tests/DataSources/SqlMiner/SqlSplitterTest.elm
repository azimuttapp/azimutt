module DataSources.SqlMiner.SqlSplitterTest exposing (..)

import DataSources.SqlMiner.SqlParser exposing (buildStatements, splitLines)
import Expect
import Libs.Nel as Nel
import Test exposing (Test, describe, test)


suite : Test
suite =
    describe "SqlSplitter"
        [ describe "comments and blank lines"
            [ testSplit "comment line before the closing parenthesis"
                [ "CREATE TABLE users (", "  id int", "  -- name text,", ");", "CREATE TABLE posts (id int);" ]
                [ [ "CREATE TABLE users (", "id int", ");" ], [ "CREATE TABLE posts (id int);" ] ]
            , testSplit "blank lines inside a statement"
                [ "CREATE TABLE users (", "", "  id int,", "", "  name text", "", ");" ]
                [ [ "CREATE TABLE users (", "id int,", "name text", ");" ] ]
            , testSplit "blank lines inside a view"
                [ "CREATE VIEW v AS", "", "SELECT id", "", "FROM users", "-- comment", "WHERE id > 1;" ]
                [ [ "CREATE VIEW v AS", "SELECT id", "FROM users", "WHERE id > 1;" ] ]
            , testSplit "multi-line comment inside a statement"
                [ "CREATE TABLE users (", "  id int, /* it's", "  name; text,", "  */ email text", ");" ]
                [ [ "CREATE TABLE users (", "id int,", "email text", ");" ] ]
            , testSplit "trailing comments"
                [ "CREATE TABLE users ( -- the users; all", "  id int, -- it's the id, \"quoted\"", "  name text /* ex: 'a', 'b' */ NOT NULL", "); -- end" ]
                [ [ "CREATE TABLE users (", "id int,", "name text NOT NULL", ");" ] ]
            , testSplit "comment markers inside strings and identifiers"
                [ "CREATE TABLE users (", "  a text DEFAULT '-- a', -- b", "  \"b--c\" text DEFAULT 'it''s /* b */',", "  `d/*e` text,", "  [f--g] int, -- h", "  i text[] DEFAULT ARRAY['j--k'] -- l", ");" ]
                [ [ "CREATE TABLE users (", "a text DEFAULT '-- a',", "\"b--c\" text DEFAULT 'it''s /* b */',", "`d/*e` text,", "[f--g] int,", "i text[] DEFAULT ARRAY['j--k']", ");" ] ]
            , testSplit "full line comments"
                [ "# comment", "-- comment", "/* comment */", "/* comment", "   it's */", "CREATE TABLE users (id int);" ]
                [ [ "CREATE TABLE users (id int);" ] ]
            , testSplit "MySQL conditional comments"
                [ "/*!40101 SET NAMES utf8 */;", "/*!50003 CREATE*/ /*!50003 TRIGGER t BEGIN", "  SET a = 'b';", "END */;;", "CREATE TABLE users (id int);" ]
                [ [ "CREATE TABLE users (id int);" ] ]
            , testSplit "columns starting with an ignored keyword"
                [ "CREATE TABLE POSTS (", "  USER_ID NUMBER,", "  GOAL NUMBER", ");" ]
                [ [ "CREATE TABLE POSTS (", "USER_ID NUMBER,", "GOAL NUMBER", ");" ] ]
            ]
        , describe "missing semicolon"
            [ testSplit "last statement"
                [ "CREATE TABLE users (id int);", "CREATE TABLE posts (", "  id int", ")" ]
                [ [ "CREATE TABLE users (id int);" ], [ "CREATE TABLE posts (", "id int", ");" ] ]
            , testSplit "statement followed by a blank line"
                [ "SET ANSI_NULLS ON", "", "CREATE TABLE users (id int);" ]
                [ [ "SET ANSI_NULLS ON;" ], [ "CREATE TABLE users (id int);" ] ]
            , testSplit "create table statements"
                [ "CREATE TABLE users (id int)", "CREATE TABLE posts (id int)" ]
                [ [ "CREATE TABLE users (id int);" ], [ "CREATE TABLE posts (id int);" ] ]
            , testSplit "GO separator"
                [ "USE app", "GO", "SET ANSI_NULLS ON", "GO", "/****** Object:  Table ******/", "CREATE TABLE [users] (", "  [id] int", ") ON [PRIMARY]", "GO", "CREATE TABLE [posts] ([id] int);" ]
                [ [ "SET ANSI_NULLS ON;" ], [ "CREATE TABLE [users] (", "[id] int", ") ON [PRIMARY];" ], [ "CREATE TABLE [posts] ([id] int);" ] ]
            ]
        , describe "strings on several lines"
            [ testSplit "semicolon, blank line, comment and statement"
                [ "COMMENT ON TABLE users IS 'a;", "", "-- b it''s", "CREATE TABLE c;", "d';", "CREATE TABLE posts (id int);" ]
                [ [ "COMMENT ON TABLE users IS 'a;", "-- b it''s", "CREATE TABLE c;", "d';" ], [ "CREATE TABLE posts (id int);" ] ]
            , testSplit "double quotes"
                [ "CREATE TABLE users (", "  name text COMMENT \"first;", "    it's -- text\"", ");" ]
                [ [ "CREATE TABLE users (", "name text COMMENT \"first;", "it's -- text\"", ");" ] ]
            , testSplit "operator after the string"
                [ "CREATE VIEW v AS SELECT 'a", "b -- c", "d'='x' AS same;" ]
                [ [ "CREATE VIEW v AS SELECT 'a", "b -- c", "d'='x' AS same;" ] ]
            , testSplit "backslash escapes"
                [ "INSERT INTO users VALUES ('it\\'s -- a', 'b');", "INSERT INTO users VALUES ('a\\'); -- it's", "CREATE TABLE posts (id int);" ]
                [ [ "INSERT INTO users VALUES ('it\\'s -- a', 'b');" ], [ "INSERT INTO users VALUES ('a\\');" ], [ "CREATE TABLE posts (id int);" ] ]
            , testSplit "orphan quotes stay on their line"
                [ "db.users's;", "CREATE TABLE posts (id int, name text DEFAULT 'a');", "CREATE TABLE \"tags (id int);", "CREATE TABLE tags (id int);" ]
                [ [ "db.users's;" ], [ "CREATE TABLE posts (id int, name text DEFAULT 'a');" ], [ "CREATE TABLE \"tags (id int);" ], [ "CREATE TABLE tags (id int);" ] ]
            ]
        , describe "function bodies"
            [ testSplit "dollar quotes"
                [ "CREATE FUNCTION f() RETURNS int AS $$", "DECLARE", "  a text;", "", "BEGIN", "  -- it's", "  CREATE TABLE b;", "", "  IF a THEN RETURN 1; END IF;", "END;", "$$ LANGUAGE plpgsql;", "CREATE TABLE users (id int);" ]
                [ [ "CREATE FUNCTION f() RETURNS int AS $$", "DECLARE", "a text;", "BEGIN", "-- it's", "CREATE TABLE b;", "IF a THEN RETURN 1; END IF;", "END;", "$$ LANGUAGE plpgsql;" ]
                , [ "CREATE TABLE users (id int);" ]
                ]
            , testSplit "dollar quotes with a tag"
                [ "CREATE FUNCTION f() RETURNS int AS $body$", "  SELECT $1; $$ a; $$", "", "  SELECT 1;", "$body$ LANGUAGE sql;", "CREATE FUNCTION g() AS $_$ SELECT 1; $_$;", "CREATE TABLE users (id int);" ]
                [ [ "CREATE FUNCTION f() RETURNS int AS $body$", "SELECT $1; $$ a; $$", "SELECT 1;", "$body$ LANGUAGE sql;" ]
                , [ "CREATE FUNCTION g() AS $_$ SELECT 1; $_$;" ]
                , [ "CREATE TABLE users (id int);" ]
                ]
            , testSplit "begin and end"
                [ "CREATE TRIGGER t AFTER INSERT ON users FOR EACH ROW", "BEGIN", "  SELECT CASE WHEN a THEN 1 ELSE 2 END;", "", "  IF a THEN", "    UPDATE users SET a = 1;", "  END IF;", "", "  INSERT INTO posts VALUES (1);", "END;", "CREATE TABLE users (id int);" ]
                [ [ "CREATE TRIGGER t AFTER INSERT ON users FOR EACH ROW", "BEGIN", "SELECT CASE WHEN a THEN 1 ELSE 2 END;", "IF a THEN", "UPDATE users SET a = 1;", "END IF;", "INSERT INTO posts VALUES (1);", "END;" ]
                , [ "CREATE TABLE users (id int);" ]
                ]
            , testSplit "MySQL delimiters"
                [ "DELIMITER $$", "CREATE PROCEDURE p()", "BEGIN", "  SELECT 1;", "", "  SELECT 2;", "END$$", "DELIMITER ;", "CREATE TABLE users (id int);" ]
                [ [ "CREATE PROCEDURE p()", "BEGIN", "SELECT 1;", "SELECT 2;", "END;" ], [ "CREATE TABLE users (id int);" ] ]
            , testSplit "body with a create statement"
                [ "CREATE PROCEDURE p()", "BEGIN", "  SELECT 1;", "", "  CREATE TEMPORARY TABLE tmp (id int);", "END;", "CREATE TABLE users (id int);" ]
                [ [ "CREATE PROCEDURE p()", "BEGIN", "SELECT 1;", "CREATE TEMPORARY TABLE tmp (id int);", "END;" ], [ "CREATE TABLE users (id int);" ] ]
            , testSplit "keywords inside strings and identifiers"
                [ "CREATE PROCEDURE p()", "BEGIN", "  SELECT \"x BEGIN x\", 'a CASE b', `begin it`, caseé;", "END;", "CREATE TABLE users (id int);" ]
                [ [ "CREATE PROCEDURE p()", "BEGIN", "SELECT \"x BEGIN x\", 'a CASE b', `begin it`, caseé;", "END;" ], [ "CREATE TABLE users (id int);" ] ]
            , testSplit "dollars inside identifiers"
                [ "CREATE TABLE a$tag$ (id int);", "CREATE TABLE é$tag$ (id int);", "CREATE TABLE users (id int);", "COMMENT ON TABLE é$tag$ IS 'a';" ]
                [ [ "CREATE TABLE a$tag$ (id int);" ], [ "CREATE TABLE é$tag$ (id int);" ], [ "CREATE TABLE users (id int);" ], [ "COMMENT ON TABLE é$tag$ IS 'a';" ] ]
            , testSplit "body without end"
                [ "CREATE PROCEDURE p()", "BEGIN", "  SELECT 1;", "", "CREATE TABLE users (id int);" ]
                [ [ "CREATE PROCEDURE p()", "BEGIN", "SELECT 1;" ], [ "CREATE TABLE users (id int);" ] ]
            , testSplit "transactions and columns are not blocks"
                [ "BEGIN;", "CREATE TABLE users (", "  end timestamp,", "  begin timestamp", ");", "BEGIN TRANSACTION;", "CREATE TABLE posts (id int);", "END;" ]
                [ [ "BEGIN;" ], [ "CREATE TABLE users (", "end timestamp,", "begin timestamp", ");" ], [ "BEGIN TRANSACTION;" ], [ "CREATE TABLE posts (id int);" ], [ "END;" ] ]
            ]
        , describe "psql"
            [ testSplit "meta-commands"
                [ "\\restrict abc", "", "SET a = 1;", "\\unrestrict abc", "\\connect app", "\\restrict abc", "CREATE TABLE users (id int);", "\\unrestrict abc" ]
                [ [ "SET a = 1;" ], [ "CREATE TABLE users (id int);" ] ]
            , testSplit "COPY data"
                [ "COPY users (id, name) FROM stdin;", "1\tit's", "2\tCREATE TABLE a;", "\\.", "", "CREATE TABLE posts (id int);" ]
                [ [ "COPY users (id, name) FROM stdin;" ], [ "CREATE TABLE posts (id int);" ] ]
            ]
        ]


testSplit : String -> List String -> List (List String) -> Test
testSplit name content statements =
    test name
        (\_ ->
            content
                |> String.join "\n"
                |> splitLines
                |> buildStatements
                |> List.map (Nel.toList >> List.map (.text >> String.trim))
                |> Expect.equal statements
        )
