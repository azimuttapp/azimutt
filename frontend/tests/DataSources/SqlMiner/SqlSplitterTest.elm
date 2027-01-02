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
            , testSplit "comment opened after the end"
                [ "CREATE TABLE users (id int); /* a", "b */", "SET a = 1;" ]
                [ [ "CREATE TABLE users (id int);" ], [ "SET a = 1;" ] ]
            , testSplit "unclosed comment"
                [ "CREATE TABLE users (id int); /* a", "CREATE TABLE posts (id int);" ]
                [ [ "CREATE TABLE users (id int); /* a;" ], [ "CREATE TABLE posts (id int);" ] ]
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
            , describe "definitions without a blank line"
                ([ "CREATE TABLE posts (id int);"
                 , "create temporary table posts (id int);"
                 , "CREATE VIEW v AS SELECT id FROM users;"
                 , "CREATE OR REPLACE VIEW v AS SELECT id FROM users;"
                 , "CREATE INDEX i ON users (id);"
                 , "CREATE UNIQUE INDEX i ON users (id);"
                 , "CREATE TYPE t AS ENUM ('a');"
                 , "ALTER TABLE users DROP COLUMN id;"
                 , "DROP TABLE users;"
                 , "COMMENT ON TABLE users IS 'a';"
                 , "COMMENT ON COLUMN users.id IS 'a';"
                 ]
                    |> List.map (\sql -> testSplit sql [ "CREATE TABLE users (id int)", sql ] [ [ "CREATE TABLE users (id int);" ], [ sql ] ])
                )
            , describe "statements after a blank line"
                ([ "CREATE SCHEMA app;"
                 , "ALTER TYPE t ADD VALUE 'b';"
                 , "COMMENT ON SCHEMA app IS 'a';"
                 , "INSERT INTO users VALUES (1);"
                 , "INSERT OR IGNORE INTO users VALUES (1);"
                 , "DROP VIEW v;"
                 , "GRANT SELECT ON users TO admin;"
                 , "REVOKE SELECT ON users FROM admin;"
                 ]
                    |> List.map (\sql -> testSplit sql [ "CREATE TABLE users (id int)", "", sql ] [ [ "CREATE TABLE users (id int);" ], [ sql ] ])
                )
            , testSplit "definitions inside a list"
                [ "CREATE TABLE users (id int PRIMARY KEY USING INDEX (", "  CREATE UNIQUE INDEX i ON users (id)));", "GRANT CREATE SESSION,", "  CREATE TABLE,", "  CREATE VIEW", "TO admin;" ]
                [ [ "CREATE TABLE users (id int PRIMARY KEY USING INDEX (", "CREATE UNIQUE INDEX i ON users (id)));" ], [ "GRANT CREATE SESSION,", "CREATE TABLE,", "CREATE VIEW", "TO admin;" ] ]
            , testSplit "column named like a definition"
                [ "CREATE TABLE users (", "  id int,", "  -- comment", "  alter integer,", "", "  create timestamp", ");" ]
                [ [ "CREATE TABLE users (", "id int,", "alter integer,", "create timestamp", ");" ] ]
            , testSplit "alter column after a blank line"
                [ "ALTER TABLE users", "", "  ALTER COLUMN id SET DEFAULT 1;" ]
                [ [ "ALTER TABLE users", "ALTER COLUMN id SET DEFAULT 1;" ] ]
            , testSplit "transaction and declare"
                [ "BEGIN TRANSACTION", "CREATE TABLE users (id int)", "DECLARE @x int", "CREATE TABLE posts (id int);" ]
                [ [ "BEGIN TRANSACTION;" ], [ "CREATE TABLE users (id int)", "DECLARE @x int;" ], [ "CREATE TABLE posts (id int);" ] ]
            , testSplit "create table statements"
                [ "CREATE TABLE users (id int)", "CREATE TABLE posts (id int)" ]
                [ [ "CREATE TABLE users (id int);" ], [ "CREATE TABLE posts (id int);" ] ]
            , testSplit "lowercase go separator"
                [ "create table users (id int)", "go", "create procedure p as select 1", "go", "create table posts (", "  use text,", "  go text", ");" ]
                [ [ "create table users (id int);" ], [ "create procedure p as select 1;" ], [ "create table posts (", "use text,", "go text", ");" ] ]
            , testSplit "slash separator"
                [ "CREATE TABLE users (id int)", "/", "CREATE OR REPLACE TRIGGER t BEFORE INSERT ON users", "BEGIN", "  NULL;", "END;", "/", "CREATE TABLE posts (id int);" ]
                [ [ "CREATE TABLE users (id int);" ], [ "CREATE OR REPLACE TRIGGER t BEFORE INSERT ON users", "BEGIN", "NULL;", "END;" ], [ "CREATE TABLE posts (id int);" ] ]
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
            , testSplit "backslash escapes on several lines"
                [ "INSERT INTO users VALUES ('it\\'s", "  an other\\'s -- a;", "b');", "INSERT INTO users VALUES ('a", "C:\\');", "CREATE TABLE posts (id int);" ]
                [ [ "INSERT INTO users VALUES ('it\\'s", "an other\\'s -- a;", "b');" ], [ "INSERT INTO users VALUES ('a", "C:\\');" ], [ "CREATE TABLE posts (id int);" ] ]
            , testSplit "trailing # comments"
                [ "CREATE TABLE users (", "  id int, # it's the id", "  name text DEFAULT 'a; # b'", ");", "CREATE PROCEDURE p()", "BEGIN", "  SELECT 1; # begin the loop", "END; # end", "CREATE TABLE posts (id int);" ]
                [ [ "CREATE TABLE users (", "id int,", "name text DEFAULT 'a; # b'", ");" ], [ "CREATE PROCEDURE p()", "BEGIN", "SELECT 1;", "END;" ], [ "CREATE TABLE posts (id int);" ] ]
            , testSplit "backslash escapes in double quotes"
                [ "INSERT INTO products VALUES (1, \"15\\\" screen\");", "CREATE TABLE posts (id int);", "INSERT INTO products VALUES (2, \" 10 cm\");", "CREATE TABLE tags (id int);" ]
                [ [ "INSERT INTO products VALUES (1, \"15\\\" screen\");" ], [ "CREATE TABLE posts (id int);" ], [ "INSERT INTO products VALUES (2, \" 10 cm\");" ], [ "CREATE TABLE tags (id int);" ] ]
            , testSplit "backslash escapes in double quotes on several lines"
                [ "INSERT INTO products VALUES (1, \"15\\\" screen", "a 17\\\" screen; \\\"b\\\";", "black\", \"x\");", "CREATE TABLE posts (id int);", "INSERT INTO products VALUES (2, \" a", "b\");", "CREATE TABLE tags (id int);" ]
                [ [ "INSERT INTO products VALUES (1, \"15\\\" screen", "a 17\\\" screen; \\\"b\\\";", "black\", \"x\");" ], [ "CREATE TABLE posts (id int);" ], [ "INSERT INTO products VALUES (2, \" a", "b\");" ], [ "CREATE TABLE tags (id int);" ] ]
            , testSplit "paths in double quotes"
                [ "INSERT INTO files VALUES (\"C:\\\", \"a -- b\"); -- c", "INSERT INTO files VALUES (1, \"C:\\\");", "CREATE TABLE posts (id int);" ]
                [ [ "INSERT INTO files VALUES (\"C:\\\", \"a -- b\");" ], [ "INSERT INTO files VALUES (1, \"C:\\\");" ], [ "CREATE TABLE posts (id int);" ] ]
            , testSplit "quote in a trailing # comment"
                [ "CREATE TABLE users (", "  id int # it's the id", ");", "INSERT INTO users VALUES (1);", "CREATE TABLE posts (name text DEFAULT ' ');" ]
                [ [ "CREATE TABLE users (", "id int # it's the id", ");" ], [ "INSERT INTO users VALUES (1);" ], [ "CREATE TABLE posts (name text DEFAULT ' ');" ] ]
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
            , testSplit "other MySQL delimiters"
                [ "DELIMITER ;;", "CREATE PROCEDURE p()", "BEGIN", "  SELECT 1;", "END ;;", "DELIMITER //", "CREATE PROCEDURE q() SELECT 1", "//", "DELIMITER ;", "CREATE TABLE users (id int);" ]
                [ [ "CREATE PROCEDURE p()", "BEGIN", "SELECT 1;", "END;" ], [ "CREATE PROCEDURE q() SELECT 1;" ], [ "CREATE TABLE users (id int);" ] ]
            , testSplit "MySQL delimiter without reset"
                [ "DELIMITER $$", "CREATE PROCEDURE p()", "BEGIN", "  SELECT 1;", "END$$", "CREATE TABLE users (id int);", "INSERT INTO users VALUES (1);", "CREATE TYPE t AS ENUM ('a');" ]
                [ [ "CREATE PROCEDURE p()", "BEGIN", "SELECT 1;", "END;" ], [ "CREATE TABLE users (id int);" ], [ "INSERT INTO users VALUES (1);" ], [ "CREATE TYPE t AS ENUM ('a');" ] ]
            , testSplit "columns named delimiter"
                [ "CREATE TABLE users (", "  delimiter text,", "  delimiter VARCHAR(5),", "  delimiter [nvarchar](5),", "  delimiter \"char\",", "  delimiter", "  text", ");", "INSERT INTO users VALUES (1);" ]
                [ [ "CREATE TABLE users (", "delimiter text,", "delimiter VARCHAR(5),", "delimiter [nvarchar](5),", "delimiter \"char\",", "delimiter", "text", ");" ], [ "INSERT INTO users VALUES (1);" ] ]
            , testSplit "parameters named like a block"
                [ "ALTER FUNCTION f(begin date, x numeric(3,2)) OWNER TO me;", "CREATE TABLE users (id int);" ]
                [ [ "ALTER FUNCTION f(begin date, x numeric(3,2)) OWNER TO me;" ], [ "CREATE TABLE users (id int);" ] ]
            , testSplit "anonymous block"
                [ "BEGIN", "  CASE a WHEN 1 THEN", "    SELECT 1;", "  END CASE;", "  SELECT 2;", "END;", "CREATE TABLE users (id int);" ]
                [ [ "BEGIN", "CASE a WHEN 1 THEN", "SELECT 1;", "END CASE;", "SELECT 2;", "END;" ], [ "CREATE TABLE users (id int);" ] ]
            , testSplit "tables inside a block"
                [ "BEGIN TRY", "  BEGIN TRANSACTION;", "", "  CREATE TABLE users (id int);", "", "  CREATE TABLE posts (id int);", "", "  COMMIT TRANSACTION;", "END TRY" ]
                [ [ "BEGIN TRY", "BEGIN TRANSACTION;" ], [ "CREATE TABLE users (id int);" ], [ "CREATE TABLE posts (id int);" ], [ "COMMIT TRANSACTION;" ], [ "END TRY;" ] ]
            , testSplit "tables inside a block without semicolon or blank line"
                [ "BEGIN", "  CREATE TABLE users (id int);", "  CREATE TABLE posts (id int);", "  ALTER TABLE posts DROP COLUMN id;", "END" ]
                [ [ "BEGIN;" ], [ "CREATE TABLE users (id int);" ], [ "CREATE TABLE posts (id int);" ], [ "ALTER TABLE posts DROP COLUMN id;" ], [ "END;" ] ]
            , testSplit "unclosed dollar quotes"
                [ "CREATE FUNCTION f() AS $$ SELECT 1;", "CREATE TABLE users (id int);" ]
                [ [ "CREATE FUNCTION f() AS $$ SELECT 1;" ], [ "CREATE TABLE users (id int);" ] ]
            , testSplit "transactions and columns are not blocks"
                [ "BEGIN;", "CREATE TABLE users (", "  end timestamp,", "  begin timestamp", ");", "BEGIN TRANSACTION;", "CREATE TABLE posts (id int);", "END;" ]
                [ [ "BEGIN;" ], [ "CREATE TABLE users (", "end timestamp,", "begin timestamp", ");" ], [ "BEGIN TRANSACTION;" ], [ "CREATE TABLE posts (id int);" ], [ "END;" ] ]
            ]
        , describe "psql"
            [ testSplit "meta-commands"
                [ "\\restrict abc", "", "SET a = 1;", "\\unrestrict abc", "\\connect app", "\\restrict abc", "CREATE TABLE users (id int);", "\\unrestrict abc" ]
                [ [ "SET a = 1;" ], [ "CREATE TABLE users (id int);" ] ]
            , testSplit "meta-commands after a statement without semicolon"
                [ "CREATE TABLE users (id int)", "\\d users", "SELECT 1", "\\! ls", "\\?", "INSERT INTO users VALUES (1);" ]
                [ [ "CREATE TABLE users (id int);" ], [ "SELECT 1;" ], [ "INSERT INTO users VALUES (1);" ] ]
            , testSplit "COPY without end"
                [ "COPY users (id) FROM stdin;", "CREATE TABLE posts (id int);" ]
                [ [ "COPY users (id) FROM stdin;" ], [ "CREATE TABLE posts (id int);" ] ]
            , testSplit "COPY without end before a complete one"
                [ "COPY users (id) FROM stdin;", "CREATE TABLE posts (id int);", "COPY posts (id) FROM stdin;", "1", "\\.", "CREATE TABLE tags (id int);" ]
                [ [ "COPY users (id) FROM stdin;" ], [ "CREATE TABLE posts (id int);" ], [ "COPY posts (id) FROM stdin;" ], [ "CREATE TABLE tags (id int);" ] ]
            , testSplit "COPY data"
                [ "COPY users (id, name) FROM stdin;", "1\tit's", "2\tCREATE TABLE a;", "\\.", "", "CREATE TABLE posts (id int);" ]
                [ [ "COPY users (id, name) FROM stdin;" ], [ "CREATE TABLE posts (id int);" ] ]
            ]
        , test "line numbers"
            (\_ ->
                [ "-- comment", "CREATE TABLE users (", "", "  /* a", "  b */ id int", ");", "", "CREATE TABLE posts (id int)" ]
                    |> String.join "\n"
                    |> splitLines
                    |> buildStatements
                    |> List.map (Nel.toList >> List.map .index)
                    |> Expect.equal [ [ 1, 4, 5 ], [ 7 ] ]
            )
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
