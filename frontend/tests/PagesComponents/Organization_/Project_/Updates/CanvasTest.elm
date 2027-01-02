module PagesComponents.Organization_.Project_.Updates.CanvasTest exposing (..)

import Expect
import Fuzz
import Json.Decode as Decode
import Json.Encode as Encode
import Libs.Html.Events exposing (wheelDecoder)
import Libs.Models.Delta as Delta exposing (Delta)
import Libs.Models.Platform exposing (Platform(..))
import Libs.Models.Position as Position exposing (Position)
import Libs.Models.Size exposing (Size)
import Models.Area as Area
import Models.ErdProps exposing (ErdProps)
import Models.Position as Position
import Models.Project.CanvasProps exposing (CanvasProps)
import Models.Size as Size
import PagesComponents.Organization_.Project_.Updates.Canvas exposing (computeFit, handleWheel, performZoom)
import Services.Lenses exposing (mapPosition)
import Test exposing (Test, describe, fuzz, test)
import TestHelpers.Fuzzers exposing (positionViewport)
import TestHelpers.ProjectFuzzers exposing (canvasProps)


suite : Test
suite =
    describe "PagesComponents.Organization_.Project_.Updates.Canvas"
        [ describe "performZoom"
            [ test "basic" (\_ -> CanvasProps (canvasPos 0 0) 1 |> performZoom erdElem 0.5 (viewportPos 50 50) |> Tuple.first |> Expect.equal (CanvasProps (canvasPos -25 -25) 1.5))
            , test "basic round trip" (\_ -> CanvasProps (canvasPos 0 0) 1 |> performZoom erdElem 0.5 (viewportPos 50 50) |> Tuple.first |> performZoom erdElem -0.5 (viewportPos 50 50) |> Tuple.first |> Expect.equal (CanvasProps (canvasPos 0 0) 1))
            , test "complex" (\_ -> CanvasProps (canvasPos 50 20) 0.5 |> performZoom erdElem 0.1 (viewportPos 200 300) |> Tuple.first |> Expect.equal (CanvasProps (canvasPos 20 -36) 0.6))
            , fuzz (Fuzz.pair positionViewport canvasProps) "no change" (\( pos, props ) -> props |> performZoom erdElem 0 pos |> Tuple.first |> Expect.equal (props |> mapPosition Position.roundDiagram))

            --, fuzz (tuple3 ( float, positionViewport, canvasProps )) "round trip" (\( delta, pos, props ) -> props |> performZoom erdElem delta pos |> performZoom erdElem -delta pos |> Expect.equal (props |> mapPosition Position.roundCanvas))
            ]
        , describe "handleWheel"
            [ test "scroll moves the diagram" (\_ -> wheel Mac { meta = False, ctrl = False } 100 |> Expect.equal (Ok (CanvasProps (canvasPos 0 -100) 1)))
            , test "Mac: Cmd + wheel speed" (\_ -> wheel Mac { meta = True, ctrl = False } -100 |> expectZoom 1.1)
            , test "PC: Ctrl + wheel speed" (\_ -> wheel PC { meta = False, ctrl = True } -100 |> expectZoom 1.1)
            , test "PC: small deltas keep the same speed" (\_ -> wheel PC { meta = False, ctrl = True } -5 |> expectZoom 1.005)
            , test "Mac: pinch out zooms in, as much as the fingers" (\_ -> wheel Mac { meta = False, ctrl = True } -5 |> expectZoom 1.05)
            , test "Mac: pinch in zooms out, as much as the fingers" (\_ -> wheel Mac { meta = False, ctrl = True } 5 |> expectZoom 0.95)
            , test "Mac: Ctrl + mouse wheel looks like a pinch, zoom in is limited" (\_ -> wheel Mac { meta = False, ctrl = True } -100 |> expectZoom 1.25)
            , test "Mac: Ctrl + mouse wheel looks like a pinch, zoom out is limited" (\_ -> wheel Mac { meta = False, ctrl = True } 100 |> expectZoom 0.75)
            ]
        , describe "computeFit"
            [ test "no change" (\_ -> computeFit (inArea Position.zero (Size 50 50)) 0 (inArea Position.zero (Size 50 50)) 1 |> Expect.equal ( 1, Delta.zero ))
            , test "no change with padding" (\_ -> computeFit (inArea Position.zero (Size 70 70)) 10 (inArea (Position 10 10) (Size 50 50)) 1 |> Expect.equal ( 1, Delta.zero ))
            , test "no change with vertical space" (\_ -> computeFit (inArea Position.zero (Size 50 70)) 0 (inArea Position.zero (Size 50 50)) 1 |> Expect.equal ( 1, Delta 0 10 ))
            , test "no change with horizontal space" (\_ -> computeFit (inArea Position.zero (Size 70 50)) 0 (inArea Position.zero (Size 50 50)) 1 |> Expect.equal ( 1, Delta 10 0 ))
            , test "grow" (\_ -> computeFit (inArea Position.zero (Size 100 100)) 0 (inArea Position.zero (Size 50 50)) 0.5 |> Expect.equal ( 1, Delta.zero ))

            -- , test "complex" (\_ -> computeFit (Area 315 25 863 412) 10 (Area 23 42 465 386) 1.5 |> Expect.equal ( 1.6293604651162794, Position 8.246208742194483 -35.8626226583408 ))
            ]
        ]


wheel : Platform -> { meta : Bool, ctrl : Bool } -> Float -> Result Decode.Error CanvasProps
wheel platform keys deltaY =
    Encode.object
        [ ( "clientX", Encode.float 0 )
        , ( "clientY", Encode.float 0 )
        , ( "pageX", Encode.float 0 )
        , ( "pageY", Encode.float 0 )
        , ( "deltaX", Encode.float 0 )
        , ( "deltaY", Encode.float deltaY )
        , ( "metaKey", Encode.bool keys.meta )
        , ( "ctrlKey", Encode.bool keys.ctrl )
        , ( "altKey", Encode.bool False )
        , ( "shiftKey", Encode.bool False )
        ]
        |> Decode.decodeValue (wheelDecoder platform)
        |> Result.map (\event -> CanvasProps (canvasPos 0 0) 1 |> handleWheel event erdElem |> Tuple.first)


expectZoom : Float -> Result Decode.Error CanvasProps -> Expect.Expectation
expectZoom expected result =
    result |> Result.map .zoom |> Result.withDefault 0 |> Expect.within (Expect.Absolute 0.0001) expected


erdElem : ErdProps
erdElem =
    { position = Position 0 0 |> Position.viewport, size = Size 0 0 |> Size.viewport }


inArea : Position -> Size -> Area.Canvas
inArea pos size =
    Area.Canvas (Position.canvas pos) (Size.canvas size)


viewportPos : Float -> Float -> Position.Viewport
viewportPos x y =
    Position x y |> Position.viewport


canvasPos : Float -> Float -> Position.Diagram
canvasPos x y =
    Position x y |> Position.diagram
