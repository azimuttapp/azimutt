module DataSources.SqlMiner.SqlParserTest exposing (..)

import DataSources.SqlMiner.Parsers.AlterTable exposing (TableConstraint(..), TableUpdate(..))
import DataSources.SqlMiner.SqlParser exposing (Command(..), buildStatements, parse, parseCommand, splitLines)
import DataSources.SqlMiner.TestHelpers.Tests exposing (parsedColumn, parsedTable, testStatement)
import Expect
import Libs.Nel as Nel exposing (Nel)
import Test exposing (Test, describe, test)


suite : Test
suite =
    describe "SqlParser"
        [ describe "buildStatements"
            [ testBuildStatements "basic"
                """-- a comment

                   CREATE TABLE public.users (
                     id bigint NOT NULL,
                     name character varying(255)
                   );

                   /* comment */
                   COMMENT ON TABLE public.users IS 'A comment ; ''tricky'' one';

                   /*
                    * comment
                    */
                   ALTER TABLE ONLY public.users
                     ADD CONSTRAINT users_id_pkey PRIMARY KEY (id);"""
                [ """CREATE TABLE public.users (
                       id bigint NOT NULL,
                       name character varying(255)
                     );"""
                , """COMMENT ON TABLE public.users IS 'A comment ; ''tricky'' one';"""
                , """ALTER TABLE ONLY public.users
                       ADD CONSTRAINT users_id_pkey PRIMARY KEY (id);"""
                ]
            , testBuildStatements "nested begin"
                """CREATE FUNCTION public.set_log_min_duration(integer) RETURNS void
                       LANGUAGE plpgsql STRICT SECURITY DEFINER
                       SET search_path TO 'pg_catalog', 'pg_temp'
                   AS $_$
                   BEGIN
                       EXECUTE 'SET log_min_duration_statement = ' || $1::text;
                   END
                   $_$;"""
                [ """CREATE FUNCTION public.set_log_min_duration(integer) RETURNS void
                         LANGUAGE plpgsql STRICT SECURITY DEFINER
                         SET search_path TO 'pg_catalog', 'pg_temp'
                     AS $_$
                     BEGIN
                         EXECUTE 'SET log_min_duration_statement = ' || $1::text;
                     END
                     $_$;""" ]
            , testBuildStatements "with markers"
                """alter table event.event add constraint event_event_type__name_fkey
                   foreign key (event_type__name)
                   references event.event_type (event_type__name)
                   match simple
                   on delete restrict
                   on update restrict;

                   create or replace function event.dispatch()
                       returns trigger
                       language plpgsql
                   as
                   $$
                   declare
                       key text;
                       value text;
                       subscription_id uuid;
                   begin
                       for key, value in select * from jsonb_each_text(new.labels) limit 50
                           loop
                               for subscription_id in
                                   select subscription__id
                                   from webhook.subscription
                                   where is_enabled
                                     and label_key = key
                                     and label_value = value
                                   loop
                                       raise notice '[event %] matching subscription: %', event__id, subscription_id;
                                       insert into webhook.request_attempt (event__id, subscription__id)
                                       values (new.event__id, subscription_id);
                                   end loop;
                           end loop;
                       update event.event set dispatched_at = statement_timestamp() where event__id = new.event__id;
                       return new;
                   end;
                   $$;

                   create schema webhook;"""
                [ """alter table event.event add constraint event_event_type__name_fkey
                     foreign key (event_type__name)
                     references event.event_type (event_type__name)
                     match simple
                     on delete restrict
                     on update restrict;"""
                , """create or replace function event.dispatch()
                         returns trigger
                         language plpgsql
                     as
                     $$
                     declare
                         key text;
                         value text;
                         subscription_id uuid;
                     begin
                         for key, value in select * from jsonb_each_text(new.labels) limit 50
                             loop
                                 for subscription_id in
                                     select subscription__id
                                     from webhook.subscription
                                     where is_enabled
                                       and label_key = key
                                       and label_value = value
                                     loop
                                         raise notice '[event %] matching subscription: %', event__id, subscription_id;
                                         insert into webhook.request_attempt (event__id, subscription__id)
                                         values (new.event__id, subscription_id);
                                     end loop;
                             end loop;
                         update event.event set dispatched_at = statement_timestamp() where event__id = new.event__id;
                         return new;
                     end;
                     $$;"""
                , "create schema webhook;"
                ]
            , testBuildStatements "case blocks"
                """PRAGMA foreign_keys=OFF;

                   CREATE VIEW `tasks_view` as
                   select
                   `tasks`.`ulid` as `ulid`,
                   ifnull(`tasks`.`priority_adjustment`, 0.0)
                    + case   when waiting_utc is null then 0.0
                    when waiting_utc >= datetime('now') then 0.0
                    when waiting_utc <  datetime('now') then -10.0
                   end
                   as `priority`
                   from
                   `tasks`;

                   CREATE TRIGGER `set_modified_utc_after_update`
                   after update on `tasks`
                   when `new`.`modified_utc` is `old`.`modified_utc`
                   begin
                    update `tasks`
                   set `modified_utc` = datetime('now')
                   where `ulid` = `new`.`ulid`
                   ;
                   end;"""
                [ "PRAGMA foreign_keys=OFF;"
                , """CREATE VIEW `tasks_view` as
                     select
                     `tasks`.`ulid` as `ulid`,
                     ifnull(`tasks`.`priority_adjustment`, 0.0)
                      + case   when waiting_utc is null then 0.0
                      when waiting_utc >= datetime('now') then 0.0
                      when waiting_utc <  datetime('now') then -10.0
                     end
                     as `priority`
                     from
                     `tasks`;"""
                , """CREATE TRIGGER `set_modified_utc_after_update`
                     after update on `tasks`
                     when `new`.`modified_utc` is `old`.`modified_utc`
                     begin
                      update `tasks`
                     set `modified_utc` = datetime('now')
                     where `ulid` = `new`.`ulid`
                     ;
                     end;"""
                ]
            , testBuildStatements "start/end block both on same line"
                """CREATE TEXT SEARCH CONFIGURATION public.doctolib_name_search (
                    PARSER = pg_catalog."default" );

                CREATE FUNCTION public.yaml_to_json(input text) RETURNS json
                    LANGUAGE plpgsql
                    AS $$ BEGIN RETURN '{}'::json; END; $$;"""
                [ """CREATE TEXT SEARCH CONFIGURATION public.doctolib_name_search (
                      PARSER = pg_catalog."default" );"""
                , """CREATE FUNCTION public.yaml_to_json(input text) RETURNS json
                      LANGUAGE plpgsql
                      AS $$ BEGIN RETURN '{}'::json; END; $$;"""
                ]
            ]
        , describe "parse"
            [ test "comments in a table"
                (\_ ->
                    """CREATE TABLE posts (
                         status text CHECK (status IN (
                           'draft', -- it's new, 'not' ready
                           'done' -- 'published', 'archived'
                         )),

                         -- relations
                         author int REFERENCES users(id) -- ex: 1, 2
                         -- reviewer int,
                       );"""
                        |> parse
                        |> Expect.equal
                            ( []
                            , [ CreateTable
                                    { parsedTable
                                        | table = "posts"
                                        , columns =
                                            Nel { parsedColumn | name = "status", kind = "text", check = Just "status IN ( 'draft', 'done' )" }
                                                [ { parsedColumn | name = "author", kind = "int", foreignKey = Just ( Nothing, { schema = Nothing, table = "users", column = Just "id" } ) } ]
                                    }
                              ]
                            )
                )
            ]
        , describe "parseCommand"
            [ testStatement ( parseCommand, "parse create table" )
                "CREATE TABLE aaa.bbb (ccc int);"
                (CreateTable { parsedTable | schema = Just "aaa", table = "bbb", columns = Nel { parsedColumn | name = "ccc", kind = "int" } [] })
            , testStatement ( parseCommand, "parse alter table" )
                "ALTER TABLE ONLY public.t2 ADD CONSTRAINT t2_id_pkey PRIMARY KEY (id);"
                (AlterTable (AddTableConstraint (Just "public") "t2" (ParsedPrimaryKey (Just "t2_id_pkey") (Nel "id" []))))
            , testStatement ( parseCommand, "parse table comment" )
                "COMMENT ON TABLE public.table1 IS 'A comment';"
                (TableComment { schema = Just "public", table = "table1", comment = "A comment" })
            , testStatement ( parseCommand, "parse column comment" )
                "COMMENT ON COLUMN public.table1.col IS 'A comment';"
                (ColumnComment { schema = Just "public", table = "table1", column = "col", comment = "A comment" })
            , testStatement ( parseCommand, "parse lowercase" )
                "comment on column public.table1.col is 'A comment';"
                (ColumnComment { schema = Just "public", table = "table1", column = "col", comment = "A comment" })
            , testStatement ( parseCommand, "ignore CREATE RULE" )
                "CREATE RULE pg_settings_n AS ON UPDATE TO pg_catalog.pg_settings DO INSTEAD NOTHING;"
                (Ignored (Nel { index = 0, text = "CREATE RULE pg_settings_n AS ON UPDATE TO pg_catalog.pg_settings DO INSTEAD NOTHING;" } []))
            , testStatement ( parseCommand, "ignore GO" )
                "GO /****** Object:  Schema [api]    Script Date: 6-9-2021 13:53:38 ******/ CREATE SCHEMA [api] ;"
                (Ignored (Nel { index = 0, text = "GO /****** Object:  Schema [api]    Script Date: 6-9-2021 13:53:38 ******/ CREATE SCHEMA [api] ;" } []))
            ]
        ]


testBuildStatements : String -> String -> List String -> Test
testBuildStatements name content statements =
    test name
        (\_ ->
            content
                |> splitLines
                |> buildStatements
                |> List.map (\s -> s |> Nel.toList |> List.map .text |> List.map String.trim)
                |> Expect.equal (statements |> List.map (\s -> s |> String.split "\n" |> List.map String.trim))
        )
