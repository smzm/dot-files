.pragma library

// Icon shapes on a 24x24 grid, in the style of modern line icon sets:
// round caps, round joins, 2px strokes. Every icon has up to two paths:
//   stroke  drawn as an outline
//   fill    drawn solid (with a thin rounded edge so corners look soft)
var defs = {
    bluetooth: {
        stroke: "M6.5 7.5 L17 16.5 L12 21 V3 L17 7.5 L6.5 16.5"
    },
    headphones: {
        stroke: "M4 14 V12 A8 8 0 0 1 20 12 V14 M4 14 H7 V19 H5.5 A1.5 1.5 0 0 1 4 17.5 Z M20 14 H17 V19 H18.5 A1.5 1.5 0 0 0 20 17.5 Z"
    },
    mouse: {
        stroke: "M6.5 9 A5.5 5.5 0 0 1 17.5 9 V15 A5.5 5.5 0 0 1 6.5 15 Z M12 3.5 V9"
    },
    keyboard: {
        stroke: "M4 6.5 H20 A1.5 1.5 0 0 1 21.5 8 V16 A1.5 1.5 0 0 1 20 17.5 H4 A1.5 1.5 0 0 1 2.5 16 V8 A1.5 1.5 0 0 1 4 6.5 Z M6.5 10 H6.6 M10 10 H10.1 M13.5 10 H13.6 M17 10 H17.1 M7.5 14 H16.5"
    },
    phone: {
        stroke: "M8 3.5 H16 A1.5 1.5 0 0 1 17.5 5 V19 A1.5 1.5 0 0 1 16 20.5 H8 A1.5 1.5 0 0 1 6.5 19 V5 A1.5 1.5 0 0 1 8 3.5 Z M11 17.5 H13"
    },
    gamepad: {
        stroke: "M7.5 7.5 H16.5 A4.5 4.5 0 0 1 21 12 V15 A2 2 0 0 1 17.2 15.9 L16 14 H8 L6.8 15.9 A2 2 0 0 1 3 15 V12 A4.5 4.5 0 0 1 7.5 7.5 Z M8 10.5 V13.5 M6.5 12 H9.5 M16 11 H16.1 M18 12.8 H18.1"
    },
    laptop: {
        stroke: "M6.5 5.5 H17.5 A1 1 0 0 1 18.5 6.5 V15.5 H5.5 V6.5 A1 1 0 0 1 6.5 5.5 Z M3 19 H21"
    },
    speaker: {
        stroke: "M7.5 3.5 H16.5 A1.5 1.5 0 0 1 18 5 V19 A1.5 1.5 0 0 1 16.5 20.5 H7.5 A1.5 1.5 0 0 1 6 19 V5 A1.5 1.5 0 0 1 7.5 3.5 Z M15 15.5 A3 3 0 1 1 9 15.5 A3 3 0 1 1 15 15.5 Z M12 7.5 H12.01"
    },
    play: {
        fill: "M8 5.6 L18.4 12 L8 18.4 Z"
    },
    pause: {
        fill: "M7.4 5.2 H10.4 V18.8 H7.4 Z M13.6 5.2 H16.6 V18.8 H13.6 Z"
    },
    replay: {
        stroke: "M20 11 A8 8 0 1 1 17.6 5.4 M20 4 V11 H13"
    },
    pin: {
        stroke: "M9 3.8 H15 L14 8.2 L18 12 V13.5 H13 V20.5 H11 V13.5 H6 V12 L10 8.2 Z"
    },
    pip: {
        stroke: "M4.5 5.5 H19.5 V18.5 H4.5 Z M11.5 11.5 H18 V17 H11.5 Z"
    },
    repeatone: {
        stroke: "M17 2.8 L21 6.5 L17 10.2 M21 6.5 H8.2 A4.2 4.2 0 0 0 4 10.7 V11.5 M7 21.2 L3 17.5 L7 13.8 M3 17.5 H15.8 A4.2 4.2 0 0 0 20 13.3 V12.5",
        fill: "M10.8 9.1 H12.5 V14.9 H10.8 Z"
    },
    next: {
        fill: "M6 6.2 L15.4 12 L6 17.8 Z",
        stroke: "M18.4 5.8 V18.2"
    },
    prev: {
        fill: "M18 6.2 L8.6 12 L18 17.8 Z",
        stroke: "M5.6 5.8 V18.2"
    },
    download: {
        stroke: "M12 4.5 V14.5 M7.6 10.4 L12 14.8 L16.4 10.4 M5 19.5 H19"
    },
    copy: {
        stroke: "M8 8 V5.8 A1.8 1.8 0 0 1 9.8 4 H17.2 A1.8 1.8 0 0 1 19 5.8 V13.2 A1.8 1.8 0 0 1 17.2 15 H15 M6.8 8.5 H14.2 A1.8 1.8 0 0 1 16 10.3 V18.2 A1.8 1.8 0 0 1 14.2 20 H6.8 A1.8 1.8 0 0 1 5 18.2 V10.3 A1.8 1.8 0 0 1 6.8 8.5 Z"
    },
    check: {
        stroke: "M5.2 12.6 L10 17.2 L18.8 7.2"
    },
    retry: {
        stroke: "M19.5 12 A7.5 7.5 0 1 1 16.9 6.4 M19.8 4.2 V8.4 H15.6"
    },
    playcircle: {
        stroke: "M20.5 12 A8.5 8.5 0 1 1 3.5 12 A8.5 8.5 0 1 1 20.5 12 Z",
        fill: "M10.2 8.9 L15 12 L10.2 15.1 Z"
    },
    volume: {
        stroke: "M11 5 L6.5 9 H3.5 V15 H6.5 L11 19 Z M15 9 A4.2 4.2 0 0 1 15 15 M18 6.5 A8 8 0 0 1 18 17.5"
    },
    volumelow: {
        stroke: "M11 5 L6.5 9 H3.5 V15 H6.5 L11 19 Z M15 9 A4.2 4.2 0 0 1 15 15"
    },
    volumemute: {
        stroke: "M11 5 L6.5 9 H3.5 V15 H6.5 L11 19 Z M16 9.5 L21 14.5 M21 9.5 L16 14.5"
    },
    close: {
        stroke: "M6.5 6.5 L17.5 17.5 M17.5 6.5 L6.5 17.5"
    },
    back: {
        stroke: "M14.5 5.5 L8 12 L14.5 18.5"
    },
    list: {
        stroke: "M9 6.5 H20 M9 12 H20 M9 17.5 H20 M4.4 6.5 H4.6 M4.4 12 H4.6 M4.4 17.5 H4.6"
    },
    playlist: {
        stroke: "M3.5 6 H14 M3.5 11 H14 M3.5 16 H9.5 M17 4.5 V15.2 M17 15.2 A3 2.2 0 1 1 12 16.8"
    },
    search: {
        stroke: "M10.5 17 A6.5 6.5 0 1 1 10.5 4 A6.5 6.5 0 1 1 10.5 17 Z M15.3 15.3 L20 20"
    },
    video: {
        stroke: "M4 7.5 A2 2 0 0 1 6 5.5 H14 A2 2 0 0 1 16 7.5 V16.5 A2 2 0 0 1 14 18.5 H6 A2 2 0 0 1 4 16.5 Z M16 10.5 L20.5 7.8 V16.2 L16 13.5"
    },
    stop: {
        fill: "M7.5 7.5 H16.5 V16.5 H7.5 Z"
    },
    sortdown: {
        stroke: "M12 5 V19 M6.5 13.5 L12 19 L17.5 13.5"
    },
    sortup: {
        stroke: "M12 19 V5 M6.5 10.5 L12 5 L17.5 10.5"
    },
    folder: {
        stroke: "M3.5 7.5 A2 2 0 0 1 5.5 5.5 H9.5 L11.5 8 H18.5 A2 2 0 0 1 20.5 10 V17 A2 2 0 0 1 18.5 19 H5.5 A2 2 0 0 1 3.5 17 Z"
    },
    tag: {
        stroke: "M3.5 5.2 A1.7 1.7 0 0 1 5.2 3.5 H13 L20.5 11 L11 20.5 L3.5 13 Z M8 8 H8.01"
    },
    plus: {
        stroke: "M12 5 V19 M5 12 H19"
    },
    lyrics: {
        stroke: "M5 5 H19 A2 2 0 0 1 21 7 V14.5 A2 2 0 0 1 19 16.5 H10.5 L6 20 V16.5 H5 A2 2 0 0 1 3 14.5 V7 A2 2 0 0 1 5 5 Z M7.8 9.2 H16.2 M7.8 12.4 H13"
    },
    note: {
        stroke: "M9 18 V5.4 L20 3.2 V15.6 M9 18 A3 3 0 1 1 3 18 A3 3 0 1 1 9 18 Z M20 15.6 A3 3 0 1 1 14 15.6 A3 3 0 1 1 20 15.6 Z"
    },
    trash: {
        stroke: "M4.5 7 H19.5 M9.5 7 V4.5 H14.5 V7 M6.5 7 L7.4 19.5 H16.6 L17.5 7 M10.2 10.5 V16 M13.8 10.5 V16"
    },
    gear: {
        stroke: "M15 12 A3 3 0 1 1 9 12 A3 3 0 1 1 15 12 Z M10.3 3.5 H13.7 L14.2 6 L16.1 7.1 L18.5 6.3 L20.2 9.2 L18.3 10.9 V13.1 L20.2 14.8 L18.5 17.7 L16.1 16.9 L14.2 18 L13.7 20.5 H10.3 L9.8 18 L7.9 16.9 L5.5 17.7 L3.8 14.8 L5.7 13.1 V10.9 L3.8 9.2 L5.5 6.3 L7.9 7.1 L9.8 6 Z"
    },
    sliders: {
        stroke: "M4 7 H13 M17 7 H20 M4 17 H7 M11 17 H20 M17 7 A2 2 0 1 1 13 7 A2 2 0 1 1 17 7 Z M11 17 A2 2 0 1 1 7 17 A2 2 0 1 1 11 17 Z"
    },
    cc: {
        stroke: "M5 5 H19 A2 2 0 0 1 21 7 V17 A2 2 0 0 1 19 19 H5 A2 2 0 0 1 3 17 V7 A2 2 0 0 1 5 5 Z M10.6 10 A2.5 2.5 0 1 0 10.6 14 M17.6 10 A2.5 2.5 0 1 0 17.6 14"
    },
    fullscreen: {
        stroke: "M4 9 V4 H9 M15 4 H20 V9 M20 15 V20 H15 M9 20 H4 V15"
    },
    fullscreenexit: {
        stroke: "M4 9 H9 V4 M15 4 V9 H20 M20 15 H15 V20 M9 20 V15 H4"
    },
    spinner: {
        stroke: "M12 3.5 A8.5 8.5 0 1 1 3.5 12"
    },
    monitor: {
        stroke: "M5.5 4.5 H18.5 A2 2 0 0 1 20.5 6.5 V14.5 A2 2 0 0 1 18.5 16.5 H5.5 A2 2 0 0 1 3.5 14.5 V6.5 A2 2 0 0 1 5.5 4.5 Z M9 20 H15 M12 16.5 V20"
    },
    sun: {
        stroke: "M15.5 12 A3.5 3.5 0 1 1 8.5 12 A3.5 3.5 0 1 1 15.5 12 Z M12 3.5 V5.5 M12 18.5 V20.5 M3.5 12 H5.5 M18.5 12 H20.5 M6 6 L7.4 7.4 M16.6 16.6 L18 18 M6 18 L7.4 16.6 M16.6 7.4 L18 6"
    },
    pulse: {
        stroke: "M3 12 H7 L9.5 6 L14.5 18 L17 12 H21"
    },
    clock: {
        stroke: "M21 12 A9 9 0 1 1 3 12 A9 9 0 1 1 21 12 Z M12 7 V12 L15.5 14"
    },
    moon: {
        stroke: "M20 14.5 A8 8 0 1 1 9.5 4 A6.5 6.5 0 0 0 20 14.5 Z"
    },
    textsize: {
        stroke: "M3.5 19 L8.5 6 L13.5 19 M5.3 14.6 H11.7 M15.5 19 L18.5 11.5 L21.5 19 M16.6 16.6 H20.4"
    },
    scale: {
        stroke: "M4 9 V4 H9 M4 4 L10 10 M20 15 V20 H15 M20 20 L14 14"
    }
}
