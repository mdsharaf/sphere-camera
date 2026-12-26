#ifndef SPHERE_STITCHER_H
#define SPHERE_STITCHER_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/// Return codes for [stitch_sphere_frames].
typedef enum {
  STITCH_OK = 0,
  STITCH_ERR_INVALID_ARGS = 1,
  STITCH_ERR_LOAD_FAILED = 2,
  STITCH_ERR_NOT_ENOUGH_FEATURES = 3,
  STITCH_ERR_CAMERA_PARAMS = 4,
  STITCH_ERR_OPENCV_UNAVAILABLE = 5,
  STITCH_ERR_WRITE_FAILED = 6,
} StitchStatus;

/// Stitches [frame_count] JPEG images listed in [frame_paths] into an
/// equirectangular panorama written to [output_path].
///
/// [quaternions] is an optional array of `4 * frame_count` doubles (`[x, y, z, w]`
/// per frame) used for quaternion-seeded spherical fallback on low-texture rooms.
/// [max_input_dim] downscales input frames (e.g. 2400) to keep mobile RAM safe.
int32_t stitch_sphere_frames(
    const char** frame_paths,
    const double* quaternions,
    int32_t frame_count,
    const char* output_path,
    int32_t max_input_dim);

#ifdef __cplusplus
}
#endif

#endif  // SPHERE_STITCHER_H
