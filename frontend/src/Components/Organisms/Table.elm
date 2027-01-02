module Components.Organisms.Table exposing (Actions, CheckConstraint, Column, DocState, IndexConstraint, Model, NestedColumns(..), ProjectInfo, Relation, SharedDocState, State, TableConf, TableHover, UniqueConstraint, doc, docInit, table)

import Components.Atoms.Icon as Icon
import Components.Atoms.Icons as Icons
import Components.Molecules.ContextMenu as ContextMenu exposing (Direction(..), ItemAction(..))
import Components.Molecules.Dropdown as Dropdown
import Components.Molecules.Popover as Popover
import Components.Molecules.Tooltip as Tooltip
import Conf
import Dict
import ElmBook exposing (Msg)
import ElmBook.Actions as Actions exposing (logAction)
import ElmBook.Chapter as Chapter exposing (Chapter)
import Html exposing (Attribute, Html, br, button, div, span, text)
import Html.Attributes exposing (class, classList, id, style, tabindex, title, type_)
import Html.Events exposing (onClick, onMouseEnter, onMouseLeave)
import Html.Keyed as Keyed
import Html.Lazy as Lazy
import Json.Decode as Decode
import Libs.Bool as Bool
import Libs.Html as Html exposing (bText)
import Libs.Html.Attributes exposing (ariaExpanded, ariaHaspopup, css, role)
import Libs.Html.Events as Events exposing (PointerEvent, onContextMenu, onDblClick, onPointerUp)
import Libs.List as List
import Libs.Maybe as Maybe
import Libs.Models.HtmlId exposing (HtmlId)
import Libs.Models.Platform as Platform exposing (Platform)
import Libs.Models.Tag as Tag
import Libs.Models.ZoomLevel exposing (ZoomLevel)
import Libs.Nel as Nel exposing (Nel)
import Libs.String as String
import Libs.Tailwind as Tw exposing (Color, TwClass, batch, bg_50, border_500, focus, ring_500, text_500)
import Models.OrganizationId exposing (OrganizationId)
import Models.Project.ColumnPath as ColumnPath exposing (ColumnPath, ColumnPathStr)
import Models.Project.ColumnRef as ColumnRef exposing (ColumnRef)
import Models.Project.Comment as Comment
import Models.Project.ProjectId exposing (ProjectId)
import Models.Project.SchemaName exposing (SchemaName)
import Models.Project.TableId as TableId exposing (TableId)
import PagesComponents.Organization_.Project_.Models.SuggestedRelation exposing (SuggestedRelation, SuggestedRelationRef)
import Set exposing (Set)


type alias Model msg =
    { htmlId : HtmlId
    , id : TableId
    , label : String
    , isView : Bool
    , comment : Maybe String
    , notes : Maybe String
    , tags : List String
    , columns : List Column
    , hiddenColumns : List Column
    , dropdown : Maybe (Html msg)
    , state : State
    , actions : Actions msg
    , zoom : ZoomLevel
    , conf : TableConf
    , platform : Platform
    , defaultSchema : SchemaName
    }


type alias Column =
    { index : Int
    , path : ColumnPath
    , kind : String
    , kindDetails : Maybe String
    , nullable : Bool
    , default : Maybe String
    , comment : Maybe String
    , notes : Maybe String
    , tags : List String
    , isPrimaryKey : Bool
    , inRelations : List Relation
    , outRelations : List Relation
    , suggestedRelations : List SuggestedRelation
    , uniques : List UniqueConstraint
    , indexes : List IndexConstraint
    , checks : List CheckConstraint
    , children : Maybe NestedColumns
    }


type NestedColumns
    = NestedColumns Int (List Column)


type alias TableHover =
    ( TableId, Maybe ColumnPath )


type alias State =
    { color : Color
    , isHover : Bool
    , highlightedColumns : Set ColumnPathStr
    , selected : Bool
    , collapsed : Bool
    , dragging : Bool
    , openedDropdown : HtmlId
    , openedPopover : HtmlId
    , showHiddenColumns : Bool
    }


type alias Actions msg =
    { hover : Bool -> msg
    , headerClick : PointerEvent -> msg
    , headerDblClick : msg
    , headerRightClick : PointerEvent -> msg
    , headerDropdownClick : HtmlId -> msg
    , columnHover : ColumnPath -> Bool -> msg
    , columnClick : Maybe (ColumnPath -> PointerEvent -> msg)
    , columnDblClick : ColumnPath -> msg
    , columnRightClick : Int -> ColumnPath -> PointerEvent -> msg
    , notesClick : Maybe ColumnPath -> msg
    , relationsIconClick : List Relation -> Bool -> msg
    , nestedIconClick : ColumnPath -> Bool -> msg
    , hiddenColumnsHover : HtmlId -> Bool -> msg
    , hiddenColumnsClick : msg
    , addRelation : ColumnRef -> msg
    , notRelation : ColumnRef -> msg
    , createRelation : { src : ColumnRef, ref : ColumnRef } -> msg
    , noop : String -> msg
    }


type alias TableConf =
    { layout : Bool, move : Bool, select : Bool, hover : Bool }


type alias Relation =
    { column : ColumnRef, nullable : Bool, tableShown : Bool }


type alias UniqueConstraint =
    { name : String }


type alias IndexConstraint =
    { name : String }


type alias CheckConstraint =
    { name : String, predicate : Maybe String }


type alias ProjectInfo =
    { organization : Maybe { id : OrganizationId }, id : ProjectId }


table : Model msg -> Html msg
table model =
    div
        ([ id model.htmlId
         , css
            [ "inline-block bg-white rounded-lg"
            , Bool.cond model.state.isHover "shadow-lg" "shadow-md"
            , Bool.cond model.state.selected ("ring-4 " ++ ring_500 model.state.color) ""
            , Bool.cond model.state.dragging "cursor-move" ""
            ]
         ]
            ++ Bool.cond model.conf.hover [ onMouseEnter (model.actions.hover True), onMouseLeave (model.actions.hover False) ] []
        )
        [ Lazy.lazy viewHeader model
        , if model.state.collapsed then
            div [] []

          else
            div []
                [ Lazy.lazy viewColumns model
                , Lazy.lazy viewHiddenColumns model
                ]
        ]


viewHeader : Model msg -> Html msg
viewHeader model =
    let
        dropdownId : HtmlId
        dropdownId =
            model.htmlId ++ "-dropdown"

        classes : List ( String, Bool )
        classes =
            [ ( "line-through", List.member Tag.deprecated model.tags )
            , ( "text-amber-600", List.member Tag.fixme model.tags )
            , ( text_500 model.state.color, List.member Tag.highlight model.tags )
            ]
    in
    div
        [ title model.label
        , css
            [ "flex items-center justify-items-center px-3 py-1 border-t-8 border-b border-b-default-200"
            , if model.state.collapsed || (List.isEmpty model.columns && List.isEmpty model.hiddenColumns) then
                "rounded-lg"

              else
                "rounded-t-lg"
            , border_500 model.state.color
            , bg_50 (Bool.cond model.state.isHover model.state.color Tw.default)
            ]
        ]
        [ div
            ([ class "flex-grow text-center whitespace-nowrap" ]
                ++ Bool.cond model.conf.select [ onPointerUp model.actions.headerClick model.platform ] []
                ++ Bool.cond model.conf.layout [ onDblClick (\_ -> model.actions.headerDblClick) model.platform, onContextMenu model.actions.headerRightClick model.platform ] []
            )
            ([ if model.isView then
                span [ class "text-xl italic underline decoration-dotted", classList classes ] [ text model.label ] |> Tooltip.t "This is a view"

               else
                span [ class "text-xl", classList classes ] [ text model.label ]
             ]
                |> List.appendOn model.comment viewComment
                |> List.appendOn model.notes (viewNotes model Nothing)
                |> List.prependOn
                    (Maybe.when (model.tags |> List.member Tag.fixme) Icons.warning
                        |> Maybe.orElse (model.tags |> List.find (String.startsWith Tag.icon) |> Maybe.map (String.dropLeft 5 >> Icons.fromText))
                    )
                    (\i -> span [ classList classes ] [ Icon.outline i "w-4 h-4 mr-1 inline opacity-75" ])
            )
        , if model.conf.layout then
            model.dropdown
                |> Maybe.mapOrElse
                    (\dropdownContent ->
                        Dropdown.dropdown { id = dropdownId, direction = BottomLeft, isOpen = model.state.openedDropdown == dropdownId }
                            (\m ->
                                button
                                    [ type_ "button"
                                    , id m.id
                                    , onClick (model.actions.headerDropdownClick m.id)
                                    , ariaExpanded m.isOpen
                                    , ariaHaspopup "true"
                                    , css [ "flex text-sm opacity-25", focus [ "outline-none" ] ]
                                    ]
                                    [ span [ class "sr-only" ] [ text "Open table settings" ]
                                    , Icon.solid Icon.DotsVertical ""
                                    ]
                            )
                            (\_ -> dropdownContent)
                    )
                    Html.none

          else
            text ""
        ]


viewColumns : Model msg -> Html msg
viewColumns model =
    let
        columns : List ( Int, Column )
        columns =
            model.columns |> flattenColumns

        count : Int
        count =
            (columns |> List.length) + (model.hiddenColumns |> List.length)
    in
    Keyed.node "div" [] (columns |> List.indexedMap (\index ( i, c ) -> ( c.path |> ColumnPath.toString, Lazy.lazy5 viewColumn model "" (index + 1 == count) i c )))


flattenColumns : List Column -> List ( Int, Column )
flattenColumns columns =
    columns |> List.zipWithIndex |> List.concatMap (\( c, i ) -> ( i, c ) :: (c.children |> Maybe.mapOrElse (\(NestedColumns _ cols) -> cols |> flattenColumns) []))


viewHiddenColumns : Model msg -> Html msg
viewHiddenColumns model =
    if model.hiddenColumns |> List.isEmpty then
        div [] []

    else
        let
            popoverId : HtmlId
            popoverId =
                model.htmlId ++ "-hidden-columns"

            showPopover : Bool
            showPopover =
                model.state.openedPopover == popoverId && not model.state.showHiddenColumns

            popover : Html msg
            popover =
                if showPopover then
                    Keyed.node "div" [ class "py-2 rounded-lg bg-white shadow-md" ] (model.hiddenColumns |> List.indexedMap (\i c -> ( c.path |> ColumnPath.toString, Lazy.lazy5 viewColumn model "" False i c )))

                else
                    div [] []

            hiddenColumns : List ( String, Html msg )
            hiddenColumns =
                if model.state.showHiddenColumns then
                    model.hiddenColumns |> List.indexedMap (\i c -> ( c.path |> ColumnPath.toString, Lazy.lazy5 viewColumn model "opacity-50" (i == List.length model.hiddenColumns - 1) i c ))

                else
                    []

            label : String
            label =
                model.hiddenColumns |> String.pluralizeL "more column"
        in
        div []
            [ div
                ([ title label
                 , class "h-6 pl-7 pr-2 whitespace-nowrap text-default-500 opacity-50 hover:opacity-75"
                 , classList [ ( "cursor-pointer", model.conf.layout ) ]
                 ]
                    ++ Bool.cond model.conf.hover [ onMouseEnter (model.actions.hiddenColumnsHover popoverId True), onMouseLeave (model.actions.hiddenColumnsHover popoverId False) ] []
                    ++ Bool.cond model.conf.layout [ onClick model.actions.hiddenColumnsClick ] []
                )
                [ text ("... " ++ label) ]
                |> Popover.r popover showPopover
            , Keyed.node "div"
                [ class "max-h-96 overflow-y-auto pointerdown-stop"

                -- stop wheel propagation so it's not caught by the erd and moves the layout, except for a pinch: the erd zooms instead of the page
                , Html.Events.custom "wheel" (Events.wheelDecoder model.platform |> Decode.map (\e -> { message = model.actions.noop "hidden-columns-wheel", stopPropagation = not e.pinch, preventDefault = False }))

                -- stop pointerdown propagation on container so the scroll bar don't move the table
                , Html.Events.custom "pointerdown" (Events.pointerDecoder model.platform |> Decode.map (\e -> { message = model.actions.noop "hidden-columns-pointerdown", stopPropagation = e.target.className |> String.contains "pointerdown-stop", preventDefault = False }))
                ]
                hiddenColumns
            ]


viewColumn : Model msg -> TwClass -> Bool -> Int -> Column -> Html msg
viewColumn model styles isLast nestIndex column =
    div
        ([ title (ColumnPath.name column.path ++ " (" ++ column.kind ++ Bool.cond column.nullable "?" "" ++ ")")
         , css
            [ "h-6 flex items-center align-middle whitespace-nowrap relative"
            , styles
            , Bool.cond (isHighlightedColumn model column.path) (batch [ text_500 model.state.color, bg_50 model.state.color ]) "text-default-500 bg-white"
            , Bool.cond isLast "rounded-b-lg" ""
            ]
         , style "padding-left" ((column.path |> ColumnPath.parent |> Maybe.mapOrElse Nel.length 0 |> String.fromInt) ++ ".5rem")
         , style "padding-right" "0.5rem"
         ]
            ++ Bool.cond model.conf.hover [ onMouseEnter (model.actions.columnHover column.path True), onMouseLeave (model.actions.columnHover column.path False) ] []
            ++ Bool.cond model.conf.layout [ onDblClick (\_ -> model.actions.columnDblClick column.path) model.platform, onContextMenu (model.actions.columnRightClick nestIndex column.path) model.platform ] []
            ++ (model.actions.columnClick |> Maybe.mapOrElse (\action -> [ onPointerUp (action column.path) model.platform ]) [])
        )
        [ viewColumnIcon model column |> viewColumnIconDropdown model column
        , viewColumnName model column
        , viewColumnKind model column
        ]


viewColumnIcon : Model msg -> Column -> Html msg
viewColumnIcon model column =
    let
        tooltip : String
        tooltip =
            [ Bool.maybe column.isPrimaryKey "Primary key"
            , Bool.maybe (column.outRelations |> List.nonEmpty) ("Foreign key to " ++ (column.outRelations |> List.head |> Maybe.mapOrElse (.column >> ColumnRef.show model.defaultSchema) ""))
            , Bool.maybe (column.uniques |> List.nonEmpty) ("Unique constraint for " ++ (column.uniques |> List.map .name |> String.join ", "))
            , Bool.maybe (column.indexes |> List.nonEmpty) ("Indexed by " ++ (column.indexes |> List.map .name |> String.join ", "))
            , Bool.maybe (column.checks |> List.nonEmpty) ((column.checks |> String.pluralizeL "check") ++ ": " ++ (column.checks |> List.map (\c -> c.predicate |> Maybe.withDefault c.name) |> String.join ", "))
            , column.children |> Maybe.map (\(NestedColumns count _) -> "Has " ++ String.fromInt count ++ " nested columns")
            , Bool.maybe (List.member Tag.fixme column.tags) "FIXME"
            ]
                |> List.filterMap (\a -> a)
                |> String.join ", "
    in
    if column.outRelations |> List.nonEmpty then
        if (column.outRelations |> List.filter .tableShown |> List.nonEmpty) || not model.conf.layout then
            div [] [ Icon.solid Icons.columns.foreignKey "w-4 h-4" |> Tooltip.t tooltip ]

        else
            div [ css [ "cursor-pointer", text_500 model.state.color ], onClick (model.actions.relationsIconClick column.outRelations True) ]
                [ Icon.solid Icons.columns.foreignKey "w-4 h-4" |> Tooltip.t tooltip ]

    else if column.isPrimaryKey then
        div [] [ Icon.solid Icons.columns.primaryKey "w-4 h-4" |> Tooltip.t tooltip ]

    else if column.children /= Nothing then
        if column.children |> Maybe.mapOrElse (\(NestedColumns _ cols) -> cols |> List.isEmpty) True then
            div [ onClick (model.actions.nestedIconClick column.path True), class "cursor-pointer" ] [ Icon.solid Icons.columns.nested "w-4 h-4" |> Tooltip.t tooltip ]

        else
            div [ onClick (model.actions.nestedIconClick column.path False), class "cursor-pointer" ] [ Icon.solid Icons.columns.nestedOpen "w-4 h-4" |> Tooltip.t tooltip ]

    else if column.uniques |> List.nonEmpty then
        div [] [ Icon.solid Icons.columns.unique "w-4 h-4" |> Tooltip.t tooltip ]

    else if column.indexes |> List.nonEmpty then
        div [] [ Icon.solid Icons.columns.index "w-4 h-4" |> Tooltip.t tooltip ]

    else if column.checks |> List.nonEmpty then
        div [] [ Icon.solid Icons.columns.check "w-4 h-4" |> Tooltip.t tooltip ]

    else if List.member Tag.fixme column.tags then
        div [] [ Icon.outline Icons.warning "w-4 h-4 opacity-75 text-amber-600" |> Tooltip.t tooltip ]

    else if column.tags |> List.any (String.startsWith Tag.icon) then
        div [] [ Icon.outline (Icons.fromText (column.tags |> List.find (String.startsWith Tag.icon) |> Maybe.mapOrElse (String.dropLeft 5) "")) "w-4 h-4 opacity-75" ]

    else
        div [] [ Icon.solid Icon.Empty "w-4 h-4" ]


viewColumnIconDropdown : Model msg -> Column -> Html msg -> Html msg
viewColumnIconDropdown model column icon =
    let
        dropdownId : HtmlId
        dropdownId =
            model.htmlId ++ "-" ++ ColumnPath.toString column.path ++ "-dropdown"

        tablesToShow : List Relation
        tablesToShow =
            column.inRelations |> List.filterNot .tableShown |> List.groupBy (.column >> .table) |> Dict.values |> List.filterMap List.head
    in
    if List.isEmpty column.inRelations || not model.conf.layout then
        div [] [ button [ type_ "button", id dropdownId, css [ "cursor-default", focus [ "outline-none" ] ] ] [ icon ] ]

    else
        Dropdown.dropdown { id = dropdownId, direction = BottomRight, isOpen = model.state.openedDropdown == dropdownId }
            (\m ->
                button
                    [ type_ "button"
                    , id m.id
                    , onClick (model.actions.headerDropdownClick m.id)
                    , ariaExpanded m.isOpen
                    , ariaHaspopup "true"
                    , css [ Bool.cond (tablesToShow |> List.isEmpty) "" (text_500 model.state.color), focus [ "outline-none" ] ]
                    ]
                    [ icon ]
            )
            (\_ ->
                div []
                    ((column.inRelations
                        |> List.groupBy (.column >> .table)
                        |> Dict.values
                        |> List.filterMap (List.sortBy (.column >> .column >> ColumnPath.toString) >> Nel.fromList)
                        |> List.map
                            (\rels ->
                                let
                                    content : List (Html msg)
                                    content =
                                        [ Icon.solid Icons.columns.foreignKey "inline"
                                        , bText (TableId.show model.defaultSchema rels.head.column.table)
                                        , text ("." ++ (rels |> Nel.toList |> List.map (\r -> ColumnPath.show r.column.column ++ Bool.cond r.nullable "?" "") |> String.join ", "))
                                        ]
                                in
                                if rels.head.tableShown then
                                    ContextMenu.btnDisabled "py-1" content

                                else
                                    viewColumnIconDropdownItem (model.actions.relationsIconClick [ rels.head ] False) content
                            )
                     )
                        ++ (if List.length tablesToShow > 1 then
                                [ viewColumnIconDropdownItem (model.actions.relationsIconClick tablesToShow False) [ text ("Show all (" ++ (tablesToShow |> String.pluralizeL "table") ++ ")") ] ]

                            else
                                []
                           )
                    )
            )


viewColumnIconDropdownItem : msg -> List (Html msg) -> Html msg
viewColumnIconDropdownItem message content =
    button [ type_ "button", onClick message, role "menuitem", tabindex -1, css [ "py-1 block w-full text-left", focus [ "outline-none" ], ContextMenu.itemStyles ] ] content


viewColumnName : Model msg -> Column -> Html msg
viewColumnName model column =
    div [ css [ "ml-1 flex flex-grow", Bool.cond column.isPrimaryKey "font-bold" "", Bool.cond (List.member Tag.deprecated model.tags || List.member Tag.deprecated column.tags) "line-through" "" ] ]
        ([ span
            [ class "relative inline-block"
            , classList
                [ ( text_500 model.state.color ++ " underline", List.member Tag.highlight column.tags )
                , ( "text-amber-600", List.member Tag.fixme column.tags )
                ]
            ]
            [ text (ColumnPath.name column.path) ]
         ]
            |> List.appendIf (column.suggestedRelations |> List.nonEmpty) (column |> viewColumnSuggestions model)
            |> List.appendOn column.comment viewComment
            |> List.appendOn column.notes (viewNotes model (Just column.path))
        )


viewColumnSuggestions : Model msg -> Column -> Html msg
viewColumnSuggestions model column =
    let
        dropdownId : HtmlId
        dropdownId =
            model.htmlId ++ "-" ++ ColumnPath.toString column.path ++ "-suggestion-dropdown"

        columnRef : ColumnRef
        columnRef =
            { table = model.id, column = column.path }
    in
    if column.suggestedRelations |> List.nonEmpty then
        div [ class "inline relative", style "padding-left" "5px" ]
            [ div [ class "absolute", style "left" "0px", style "top" "0px" ]
                [ Dropdown.dropdown { id = dropdownId, direction = BottomRight, isOpen = model.state.openedDropdown == dropdownId }
                    (\m ->
                        button
                            [ type_ "button"
                            , id m.id
                            , onClick (model.actions.headerDropdownClick m.id)
                            , ariaExpanded m.isOpen
                            , ariaHaspopup "true"
                            , class "block h-1.5 w-1.5 rounded-full bg-red-500 ring-2 ring-white"
                            ]
                            []
                    )
                    (\_ ->
                        div []
                            ((column.suggestedRelations |> List.concatMap (viewRelationSuggestion model columnRef))
                                ++ [ ContextMenu.btn "" (model.actions.addRelation columnRef) [] [ text "Add relation" ]
                                   , ContextMenu.btn "" (model.actions.notRelation columnRef) [] [ text "Not a relation" ]
                                   ]
                            )
                    )
                ]
            ]

    else
        div [] []


viewRelationSuggestion : Model msg -> ColumnRef -> SuggestedRelation -> List (Html msg)
viewRelationSuggestion model column rel =
    rel.ref
        |> Maybe.map
            (\ref ->
                [ ContextMenu.btn ""
                    (model.actions.createRelation { src = column, ref = { table = ref.table, column = ref.column } })
                    []
                    [ text "Add relation to "
                    , bText (TableId.show model.defaultSchema ref.table)
                    , span [ class "text-gray-500" ] [ text ("" |> ColumnPath.withName ref.column) ] |> Tooltip.t ref.kind
                    , rel.when |> Maybe.map (\w -> span [] [ text " when ", span [ class "text-gray-400" ] [ text (ColumnPath.show w.column ++ "=" ++ w.value) ] ]) |> Maybe.withDefault (text "")
                    ]
                ]
            )
        |> Maybe.withDefault []


viewComment : String -> Html msg
viewComment comment =
    Icon.outline Icons.comment "w-4 ml-1 opacity-50" |> Tooltip.t (Comment.short comment)


viewNotes : Model msg -> Maybe ColumnPath -> String -> Html msg
viewNotes model column notes =
    span ([ classList [ ( "cursor-pointer", model.conf.layout ) ] ] ++ Bool.cond model.conf.layout [ onClick (model.actions.notesClick column) ] [])
        [ Icon.outline Icons.notes "w-4 ml-1 opacity-50" ]
        |> Tooltip.t (Comment.short notes)


viewColumnKind : Model msg -> Column -> Html msg
viewColumnKind model column =
    let
        opacity : TwClass
        opacity =
            Bool.cond (isHighlightedColumn model column.path) "opacity-100" "opacity-50"

        tooltip : Maybe String
        tooltip =
            [ column.kindDetails
            , column.default |> Maybe.map (\default -> "Default value: " ++ default)
            ]
                |> List.filterMap identity
                |> String.join " / "
                |> String.nonEmptyMaybe

        value : Html msg
        value =
            tooltip
                |> Maybe.mapOrElse
                    (\content -> span [ css [ "underline", opacity ] ] [ text column.kind ] |> Tooltip.t content)
                    (span [ class opacity ] [ text column.kind ])

        nullable : List (Html msg)
        nullable =
            if column.nullable then
                [ span [ class opacity ] [ text "?" ] |> Tooltip.t "nullable" ]

            else
                [ span [ class "opacity-0" ] [ text "?" ] ]
    in
    div [ class "ml-1" ] (value :: nullable)


isHighlightedColumn : Model msg -> ColumnPath -> Bool
isHighlightedColumn model path =
    (model.state.highlightedColumns |> Set.member (path |> ColumnPath.toString)) || (path |> ColumnPath.parent |> Maybe.mapOrElse (isHighlightedColumn model) False)



-- DOCUMENTATION


type alias SharedDocState x =
    { x | tableDocState : DocState }


type alias DocState =
    State


docInit : DocState
docInit =
    sample.state


updateDocState : (DocState -> DocState) -> Msg (SharedDocState x)
updateDocState transform =
    Actions.updateState (\s -> { s | tableDocState = s.tableDocState |> transform })


sampleColumn : Column
sampleColumn =
    { index = 0, path = Nel "" [], kind = "", kindDetails = Nothing, nullable = False, default = Nothing, comment = Nothing, notes = Nothing, tags = [], isPrimaryKey = False, inRelations = [], outRelations = [], suggestedRelations = [], uniques = [], indexes = [], checks = [], children = Nothing }


sample : Model (Msg x)
sample =
    { htmlId = "table-public-users"
    , id = ( "demo", "users" )
    , label = "users"
    , isView = False
    , comment = Nothing
    , notes = Nothing
    , tags = []
    , columns =
        [ { sampleColumn | path = Nel "id" [], kind = "integer", isPrimaryKey = True, inRelations = [ { column = { table = ( "demo", "accounts" ), column = ColumnPath.fromString "user" }, nullable = True, tableShown = False } ] }
        , { sampleColumn | path = Nel "name" [], kind = "character varying(120)", comment = Just "Should be unique", notes = Just "A nice note", uniques = [ { name = "users_name_unique" } ] }
        , { sampleColumn | path = Nel "email" [], kind = "character varying(120)", indexes = [ { name = "users_email_idx" } ] }
        , { sampleColumn | path = Nel "bio" [], kind = "text", checks = [ { name = "users_bio_min_length", predicate = Just "len(bio) > 3" } ] }
        , { sampleColumn | path = Nel "organization" [], kind = "integer", nullable = True, outRelations = [ { column = { table = ( "demo", "organizations" ), column = ColumnPath.fromString "id" }, nullable = True, tableShown = False } ] }
        , { sampleColumn | path = Nel "plan" [], kind = "object", children = Just (NestedColumns 1 []) }
        , { sampleColumn | path = Nel "created" [], kind = "timestamp without time zone", default = Just "CURRENT_TIMESTAMP" }
        ]
    , hiddenColumns = []
    , dropdown =
        Just
            (div [ class "z-max" ]
                ([ { label = "Menu item 1", content = Simple { action = logAction "menu item 1" } }
                 , { label = "Menu item 2"
                   , content =
                        SubMenu
                            [ { label = "Menu item 2.1", action = logAction "menu item 2.1" }
                            , { label = "Menu item 2.2", action = logAction "menu item 2.2" }
                            ]
                            BottomRight
                   }
                 ]
                    |> List.map ContextMenu.btnSubmenu
                )
            )
    , platform = Platform.PC
    , state =
        { color = Tw.indigo
        , isHover = False
        , highlightedColumns = Set.empty
        , selected = False
        , dragging = False
        , collapsed = False
        , openedDropdown = ""
        , openedPopover = ""
        , showHiddenColumns = False
        }
    , actions =
        { hover = \on -> logAction ("hover " ++ Bool.cond on "on" " off")
        , headerClick = \_ -> logAction "headerClick"
        , headerDblClick = logAction "headerDblClick"
        , headerRightClick = \_ -> logAction "headerRightClick"
        , headerDropdownClick = \id -> logAction ("headerDropdownClick " ++ id)
        , columnHover = \c on -> logAction ("columnHover " ++ ColumnPath.show c ++ " " ++ Bool.cond on "on" " off")
        , columnClick = Just (\col _ -> logAction ("columnClick " ++ ColumnPath.show col))
        , columnDblClick = \col -> logAction ("columnDblClick " ++ ColumnPath.show col)
        , columnRightClick = \_ col _ -> logAction ("columnRightClick " ++ ColumnPath.show col)
        , notesClick = \col -> logAction ("notesClick " ++ (col |> Maybe.mapOrElse ColumnPath.show "table"))
        , relationsIconClick = \refs _ -> logAction ("relationsIconClick " ++ (refs |> List.map (\r -> r.column.table |> TableId.show "") |> String.join ", "))
        , nestedIconClick = \path open -> logAction ("nestedIconClick " ++ (path |> ColumnPath.show) ++ " " ++ Bool.cond open "open" " close")
        , hiddenColumnsHover = \id _ -> logAction ("hiddenColumnsHover " ++ id)
        , hiddenColumnsClick = logAction "hiddenColumnsClick"
        , addRelation = \_ -> logAction "addRelation"
        , notRelation = \_ -> logAction "notRelation"
        , createRelation = \_ -> logAction "createRelation"
        , noop = \_ -> logAction "noop"
        }
    , zoom = 1
    , conf = { layout = True, move = True, select = True, hover = True }
    , defaultSchema = Conf.schema.default
    }


doc : Chapter (SharedDocState x)
doc =
    Chapter.chapter "Table"
        |> Chapter.renderStatefulComponentList
            [ ( "table"
              , \{ tableDocState } ->
                    table
                        { sample
                            | hiddenColumns = [ { sampleColumn | path = Nel "created" [], kind = "timestamp without time zone" } ]
                            , state = tableDocState
                            , actions =
                                { hover = \on -> updateDocState (\s -> { s | isHover = on })
                                , headerClick = \_ -> updateDocState (\s -> { s | selected = not s.selected })
                                , headerDblClick = updateDocState (\s -> s)
                                , headerRightClick = \_ -> updateDocState (\s -> s)
                                , headerDropdownClick = \id -> updateDocState (\s -> { s | openedDropdown = Bool.cond (id == s.openedDropdown) "" id })
                                , columnHover = \c on -> updateDocState (\s -> { s | highlightedColumns = Bool.cond on (Set.fromList [ ColumnPath.toString c ]) Set.empty })
                                , columnClick = Just (\col _ -> logAction ("columnClick " ++ ColumnPath.show col))
                                , columnDblClick = \col -> logAction ("columnDblClick " ++ ColumnPath.show col)
                                , columnRightClick = \_ col _ -> logAction ("columnRightClick " ++ ColumnPath.show col)
                                , notesClick = \col -> logAction ("notesClick " ++ (col |> Maybe.mapOrElse ColumnPath.show "table"))
                                , relationsIconClick = \refs _ -> logAction ("relationsIconClick " ++ (refs |> List.map (\r -> r.column.table |> TableId.show "") |> String.join ", "))
                                , nestedIconClick = \col open -> logAction ("nestedIconClick " ++ ColumnPath.show col ++ " " ++ Bool.cond open "open" " close")
                                , hiddenColumnsHover = \id _ -> updateDocState (\s -> { s | openedPopover = id })
                                , hiddenColumnsClick = updateDocState (\s -> { s | showHiddenColumns = not s.showHiddenColumns })
                                , addRelation = \_ -> logAction "addRelation"
                                , notRelation = \_ -> logAction "notRelation"
                                , createRelation = \_ -> logAction "createRelation"
                                , noop = \_ -> logAction "noop"
                                }
                        }
              )
            , ( "states"
              , \_ ->
                    div [ css [ "flex flex-wrap gap-6" ] ]
                        ([ { sample | htmlId = "View", isView = True }
                         , { sample | htmlId = "With nested", columns = sample.columns |> List.map (\c -> Bool.cond (c.path == Nel "plan" []) { c | children = Just (NestedColumns 1 [ { sampleColumn | path = Nel "plan" [ "id" ], kind = "int" } ]) } c) }
                         , { sample | htmlId = "With comment", comment = Just "Here is a comment" }
                         , { sample | htmlId = "With notes", notes = Just "Here is some notes" }
                         , { sample | htmlId = "Hover table", state = sample.state |> (\s -> { s | isHover = True }) }
                         , { sample | htmlId = "Hover column", state = sample.state |> (\s -> { s | isHover = True, highlightedColumns = Set.fromList [ "name" ] }) }
                         , { sample | htmlId = "Selected", state = sample.state |> (\s -> { s | selected = True }) }
                         , { sample | htmlId = "Dragging", state = sample.state |> (\s -> { s | dragging = True }) }
                         , { sample | htmlId = "Collapsed", state = sample.state |> (\s -> { s | collapsed = True }) }
                         , { sample | htmlId = "Settings", state = sample.state |> (\s -> { s | openedDropdown = "Settings-settings" }) }
                         , { sample | htmlId = "Hidden columns hidden", columns = sample.columns |> List.take 3, hiddenColumns = sample.columns |> List.drop 3, state = sample.state |> (\s -> { s | showHiddenColumns = False }) }
                         , { sample | htmlId = "Hidden columns visible", columns = sample.columns |> List.take 3, hiddenColumns = sample.columns |> List.drop 3, state = sample.state |> (\s -> { s | showHiddenColumns = True }) }
                         ]
                            |> List.map (\model -> div [] [ text (model.htmlId ++ ":"), br [] [], table model ])
                        )
              )
            ]
