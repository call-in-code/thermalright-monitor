"""Command line: trmonitor info | test | send IMAGE | stream | bench"""
from __future__ import annotations

import argparse
import logging
import sys
import time

import usb.core
from PIL import Image

from . import __version__
from .imaging import prepare, test_card, to_jpeg
from .protocol import LyDisplay


def cmd_info(args) -> None:
    with LyDisplay(rotate=args.rotate) as display:
        p = display.info
        print(f"panel id:      {p.device_id}")
        print(f"resolution:    {p.width}x{p.height}  (panel reports {p.reported_size[0]}x{p.reported_size[1]})")
        print(f"model code:    {p.model_code}")
        print(f"sub code:      {p.sub_code}")
        print(f"rotate 180:    {p.rotate_180}")


def cmd_test(args) -> None:
    with LyDisplay(rotate=args.rotate) as display:
        p = display.info
        display.send_jpeg(to_jpeg(prepare(test_card(p.width, p.height), p)))
        print(f"sent a {p.width}x{p.height} test card; 'TOP LEFT' should be in the top-left corner")


def cmd_send(args) -> None:
    with LyDisplay(rotate=args.rotate) as display:
        display.send_jpeg(to_jpeg(prepare(Image.open(args.image), display.info), args.quality))


def cmd_stream(args) -> None:
    from .stream import run

    run(args.rotate)


def cmd_settings(args) -> None:
    from .gui import main as gui_main

    gui_main()


def cmd_bench(args) -> None:
    with LyDisplay(rotate=args.rotate) as display:
        p = display.info
        frames = [to_jpeg(prepare(test_card(p.width, p.height).rotate(i * 3), p), args.quality)
                  for i in range(10)]
        start = time.perf_counter()
        for i in range(args.frames):
            display.send_jpeg(frames[i % len(frames)])
        elapsed = time.perf_counter() - start
        size = sum(len(f) for f in frames) // len(frames)
        print(f"{args.frames} frames of ~{size} bytes in {elapsed:.1f} s: {args.frames / elapsed:.1f} fps")


def main(argv: list[str] | None = None) -> None:
    parser = argparse.ArgumentParser(prog="trmonitor", description="Use a Thermalright LCD panel as a monitor.")
    parser.add_argument("--version", action="version", version=f"%(prog)s {__version__}")
    parser.add_argument("--log", help="write log to this file instead of stderr")
    parser.add_argument("--rotate", choices=["auto", "0", "180"], default="auto",
                        help="override the panel's orientation (default: auto)")
    sub = parser.add_subparsers(dest="command", required=True)

    sub.add_parser("info", help="show what the panel reports").set_defaults(func=cmd_info)
    sub.add_parser("test", help="show a test card").set_defaults(func=cmd_test)

    p = sub.add_parser("send", help="show one image")
    p.add_argument("image")
    p.add_argument("--quality", type=int, default=90)
    p.set_defaults(func=cmd_send)

    sub.add_parser("stream", help="mirror the matching Windows monitor onto the panel, following the "
                                  "settings file").set_defaults(func=cmd_stream)
    sub.add_parser("settings", help="open the settings window").set_defaults(func=cmd_settings)

    p = sub.add_parser("bench", help="measure how fast the panel accepts frames")
    p.add_argument("--frames", type=int, default=120)
    p.add_argument("--quality", type=int, default=85)
    p.set_defaults(func=cmd_bench)

    args = parser.parse_args(argv)
    logging.basicConfig(filename=args.log, level=logging.INFO, format="%(asctime)s %(levelname)s %(message)s")
    try:
        args.func(args)
    except FileNotFoundError as exc:
        sys.exit(f"{exc}. Is the panel plugged in?")
    except usb.core.USBError as exc:
        sys.exit(f"The panel is busy or did not answer ({exc}). Close TRCC (Thermalright Control Center) "
                 "and any other program using the panel, then try again.")
    except KeyboardInterrupt:
        pass


if __name__ == "__main__":
    main()
