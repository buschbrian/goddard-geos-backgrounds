#pragma once
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

// GEOS-FP 2D grid. Row 0 is 90S, column 0 is 180W.
enum { SALT_COLUMNS = 1152, SALT_ROWS = 721, SALT_CELLS = SALT_COLUMNS * SALT_ROWS };

// Each kind of field has its own variable, scale and colors, set in Layers.cpp.
typedef enum { SALT_LAYER_SEA_SALT = 0, SALT_LAYER_DUST, SALT_LAYER_WATER_VAPOR, SALT_LAYER_CARBON,
               SALT_LAYER_SULFATE_NITRATE, SALT_LAYER_ALL_AEROSOLS,
               SALT_LAYER_RAIN, SALT_LAYER_OBSERVED_RAIN,
               SALT_LAYER_CLOUDS, SALT_LAYER_OZONE, SALT_LAYER_CARBON_MONOXIDE, SALT_LAYER_COUNT } SaltLayer;
const char *salt_layer_variable(SaltLayer layer);
// The two ends of the layer's color scale.
float salt_layer_top(SaltLayer layer);
float salt_layer_bottom(SaltLayer layer);

typedef enum {
    SALT_DECODE_OK = 0,
    SALT_DECODE_MALFORMED,
    SALT_DECODE_WRONG_GRID,
    SALT_DECODE_BAD_VALUE,
} SaltDecodeResult;

// Reads one field of the layer from an OPeNDAP .dods reply into half floats, summing its variables
// and converting to the units shown.
// timeValue receives the server's own time coordinate for the field.
SaltDecodeResult salt_decode(SaltLayer layer, const uint8_t *bytes, size_t length, uint16_t *halfOut, double *timeValue);

typedef enum {
    SALT_PICTURE_OK = 0,
    SALT_PICTURE_EMPTY,         // no color anywhere, which is also how NASA's map server answers for a time it does not have
    SALT_PICTURE_OTHER_COLOR,   // not NASA's color table
} SaltPictureResult;

// Mm per hour for a color of NASA's pictures of IMERG: the geometric middle of its range. Below 0 if the color is not in the table.
float salt_picture_rate(uint8_t red, uint8_t green, uint8_t blue);
// Whether a PNG came whole: the header first, every part with the check sum it came with, the end last, and the picture's data, unpacked,
// exactly the rows and columns of the header. Only straight RGBA of 8 bits that is not interlaced passes.
bool salt_png_is_whole(const uint8_t *bytes, size_t length);
// Adds a picture of the whole globe, straight-alpha RGBA with 90N first, to SALT_CELLS sums. Each cell gets the mean of the pixels
// it covers, those it covers in part by that part. Clear pixels count as 0.
SaltPictureResult salt_picture_add(const uint8_t *rgba, size_t columns, size_t rows, size_t bytesPerRow, float *sum);
// The mean of this many pictures as half floats.
void salt_picture_mean(const float *sum, int count, uint16_t *halfOut);

// Whether a stored field holds only what salt_decode can write: nothing negative, missing or beyond the layer's limit.
bool salt_field_is_valid(SaltLayer layer, const uint16_t *field);

// A field in less room, every bit kept. Returns the length, or 0 if it does not fit in capacity bytes.
enum { SALT_PACKED_HEADER = 16 };
size_t salt_pack(const uint16_t *field, uint8_t *out, size_t capacity);
// False unless the bytes are one whole packed field that matches its checksum. What is in out is then of no use.
bool salt_unpack(const uint8_t *bytes, size_t length, uint16_t *out);
// The CRC-32 of zlib.
uint32_t salt_checksum(const void *bytes, size_t length);

// By night the globe is dark and more is lighter. By day it is pale and more is darker, like ink.
typedef enum { SALT_LOOK_NIGHT = 0, SALT_LOOK_DAY, SALT_LOOK_COUNT } SaltLook;
// Aurora and Ember are one ramp for every layer, so they cannot tell two layers apart.
typedef enum { SALT_PALETTE_BY_LAYER = 0, SALT_PALETTE_NEON, SALT_PALETTE_AURORA, SALT_PALETTE_EMBER, SALT_PALETTE_SOFT, SALT_PALETTE_COUNT } SaltPalette;
typedef enum { SALT_GLOBE_LIGHTS = 0, SALT_GLOBE_DARK, SALT_GLOBE_OUTLINES } SaltGlobe;
typedef struct { SaltLook look; SaltPalette palette; } SaltStyle;

// Color for a field value, as straight-alpha sRGB. Used by the globe and the on-screen scale.
void salt_color(SaltStyle style, SaltLayer layer, float value, float rgbaOut[4]);
// Position on the layer's fixed scale, 0 to 1, and the value at a position. Square root unless the layer is linear or logarithmic.
float salt_scale_position(SaltLayer layer, float value);
float salt_scale_value(SaltLayer layer, float position);

typedef struct {
    float mean;                       // area-weighted global mean
    float max, maxLatitude, maxLongitude;
    float shareAbove;                 // share of the globe above the level, 0 to 1
} SaltStats;

void salt_stats_above(const uint16_t *field, float level, SaltStats *out);
// The same for only the part of the globe from this latitude south to this latitude north.
void salt_stats_within(const uint16_t *field, float level, float latitude, SaltStats *out);

enum { SALT_MOTION_COLUMNS = 576, SALT_MOTION_ROWS = 361, SALT_MOTION_VALUES = SALT_MOTION_COLUMNS * SALT_MOTION_ROWS * 2 };

// Estimated movement from field A to the next field B, as (east, north) half floats in grid cells.
void salt_motion(SaltLayer layer, const uint16_t *fieldA, const uint16_t *fieldB, uint16_t *motionOut);

typedef struct SaltRenderer SaltRenderer;

typedef struct SaltFrame {
    SaltLayer layer;
    float centerX, centerY;   // globe center in pixels from the top left
    float radius;             // globe radius in pixels
    float centerLongitude;    // degrees east
    float centerLatitude;     // degrees north
    float zoom;               // how much closer than the whole globe, within the same disc. 0 means 1
    float saltOpacity;        // 0 to 1
    float mix;                // 0 shows field A, 1 shows field B
    int64_t idA, idB;         // stable identity of each field within its layer, so uploads happen once
    const uint16_t *fieldA;   // may be NULL: draws no salt
    const uint16_t *fieldB;
    const uint16_t *motion;   // from salt_motion for A to B, or NULL for a plain blend
    const uint16_t *motionBefore, *motionAfter;   // neighboring movements that curve the path; may be NULL
    int64_t idMotion, idBefore, idAfter;          // identity of each movement, like idA
    float scaleTop;           // 0 keeps the layer's own scale. Otherwise a cube-root scale from 0 that ends here, and color stops here too
    SaltStyle style;
    SaltGlobe globe;
    float page[3];            // sRGB behind the globe
    float borderWidth;        // of country borders, in pixels. 0 draws none
    bool hasSun;              // lights one side of the globe and leaves the city lights to the other. The day look ignores it
    float sunLongitude, sunLatitude;   // where the sun is overhead, in degrees
    const struct SaltFrame *second;   // another layer at the same mix, or NULL. Only its layer, fields and motion are read
} SaltFrame;

// device is an id<MTLDevice>. On failure returns NULL and writes a message.
SaltRenderer *salt_renderer_create(void *device, uint64_t pixelFormat, char *error, size_t errorLength);
void salt_renderer_destroy(SaltRenderer *renderer);
// How much of each texel is land, 0 to 255, into width times height bytes. Row 0 is 90N, column 0 is 180W.
// False if the bytes are not a file of tools/land.py.
bool salt_land_map(const uint8_t *bytes, size_t length, uint32_t width, uint32_t height, uint8_t *out);
// Land and water from tools/land.py, drawn into a map of this size. False if the bytes are not such a file, and then all is sea.
bool salt_renderer_set_land(SaltRenderer *renderer, const uint8_t *bytes, size_t length, uint32_t width, uint32_t height);
// The city lights, which are most of the memory. NULL frees them. Only a night globe with SALT_GLOBE_LIGHTS reads them,
// so any thread may set them while nothing like that is drawn.
bool salt_renderer_set_lights(SaltRenderer *renderer, const uint8_t *rgba, uint32_t width, uint32_t height);
// Country borders from tools/borders.py. False if the bytes are not such a file, and then there are none.
bool salt_renderer_set_borders(SaltRenderer *renderer, const uint8_t *bytes, size_t length);
// Makes the shaders for every scale in a look, and those with a sun if asked, so that no frame waits for one.
void salt_renderer_prepare(SaltRenderer *renderer, SaltLook look, SaltGlobe globe, bool withSun);
// Draws to a drawable and presents it, or to a texture and waits.
void salt_renderer_present(SaltRenderer *renderer, void *metalDrawable, const SaltFrame *frame);
void salt_renderer_draw(SaltRenderer *renderer, void *texture, const SaltFrame *frame);

// A pane of glass with the globe behind it. All in points, from the top left.
typedef struct {
    float x, y, width, height;         // the pane on its screen
    float screenWidth, screenHeight;
    float corner;                      // radius of the pane's corners
    float detail;                      // pixels to a point in the picture the glass shows, which the frame is measured in
    float strength;                    // 0 to 1
    float lampX, lampY;                // in the pane, a light that brightens the rim near it
} SaltGlass;
// Draws the globe and the glass over it. What is not globe or rim is clear. Blend it as premultiplied:
// over a dark window that adds light to what is there, and with the day look, over a light one, it is ink.
void salt_renderer_present_glass(SaltRenderer *renderer, void *metalDrawable, const SaltFrame *frame, const SaltGlass *glass);
void salt_renderer_draw_glass(SaltRenderer *renderer, void *texture, const SaltFrame *frame, const SaltGlass *glass);

#ifdef __cplusplus
}
#endif
