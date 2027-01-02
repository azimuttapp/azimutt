module Libs.Html.EventsTest exposing (..)

import Expect
import Json.Decode as Decode
import Json.Encode as Encode
import Libs.Html.Events exposing (pointerDecoder, wheelDecoder)
import Libs.Models.Platform exposing (Platform(..))
import Test exposing (Test, describe, test)


suite : Test
suite =
    describe "Libs.Html.Events"
        [ describe "wheelDecoder ctrl"
            [ testCtrl wheelDecoder "Mac: no key" Mac { meta = False, ctrl = False } False
            , testCtrl wheelDecoder "Mac: Cmd + wheel" Mac { meta = True, ctrl = False } True
            , testCtrl wheelDecoder "Mac: trackpad pinch (the browser sets ctrlKey)" Mac { meta = False, ctrl = True } True
            , testCtrl wheelDecoder "Mac: both keys" Mac { meta = True, ctrl = True } True
            , testCtrl wheelDecoder "PC: no key" PC { meta = False, ctrl = False } False
            , testCtrl wheelDecoder "PC: meta + wheel" PC { meta = True, ctrl = False } False
            , testCtrl wheelDecoder "PC: Ctrl + wheel or trackpad pinch" PC { meta = False, ctrl = True } True
            , testCtrl wheelDecoder "PC: both keys" PC { meta = True, ctrl = True } True
            ]
        , describe "pointerDecoder ctrl"
            [ testCtrl pointerDecoder "Mac: Cmd + click" Mac { meta = True, ctrl = False } True
            , testCtrl pointerDecoder "Mac: Ctrl + click is the right click" Mac { meta = False, ctrl = True } False
            , testCtrl pointerDecoder "PC: meta + click" PC { meta = True, ctrl = False } False
            , testCtrl pointerDecoder "PC: Ctrl + click" PC { meta = False, ctrl = True } True
            ]
        ]


testCtrl : (Platform -> Decode.Decoder { e | ctrl : Bool }) -> String -> Platform -> { meta : Bool, ctrl : Bool } -> Bool -> Test
testCtrl decoder name platform keys expected =
    test name (\_ -> event keys |> Decode.decodeValue (decoder platform |> Decode.map .ctrl) |> Expect.equal (Ok expected))


event : { meta : Bool, ctrl : Bool } -> Encode.Value
event keys =
    Encode.object
        [ ( "clientX", Encode.float 100 )
        , ( "clientY", Encode.float 200 )
        , ( "pageX", Encode.float 100 )
        , ( "pageY", Encode.float 200 )
        , ( "deltaX", Encode.float 0 )
        , ( "deltaY", Encode.float -5 )
        , ( "metaKey", Encode.bool keys.meta )
        , ( "ctrlKey", Encode.bool keys.ctrl )
        , ( "altKey", Encode.bool False )
        , ( "shiftKey", Encode.bool False )
        , ( "button", Encode.int 0 )
        , ( "target", Encode.object [ ( "nodeName", Encode.string "DIV" ), ( "id", Encode.string "" ), ( "className", Encode.string "" ) ] )
        ]
