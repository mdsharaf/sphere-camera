#include "stitcher.h"

#include <algorithm>
#include <string>
#include <vector>

#ifdef HAVE_OPENCV
#include <opencv2/imgcodecs.hpp>
#include <opencv2/imgproc.hpp>
#include <opencv2/stitching.hpp>
#include <opencv2/stitching/warpers.hpp>
#endif

int32_t stitch_sphere_frames(
    const char** frame_paths,
    int32_t frame_count,
    const char* output_path,
    int32_t max_input_dim) {
  if (frame_paths == nullptr || output_path == nullptr || frame_count < 2) {
    return STITCH_ERR_INVALID_ARGS;
  }

#ifndef HAVE_OPENCV
  (void)max_input_dim;
  return STITCH_ERR_OPENCV_UNAVAILABLE;
#else
  std::vector<cv::Mat> images;
  images.reserve(static_cast<size_t>(frame_count));

  for (int32_t i = 0; i < frame_count; ++i) {
    if (frame_paths[i] == nullptr) {
      return STITCH_ERR_INVALID_ARGS;
    }
    cv::Mat img = cv::imread(frame_paths[i], cv::IMREAD_COLOR);
    if (img.empty()) {
      return STITCH_ERR_LOAD_FAILED;
    }

    // Downscale to a memory-safe working resolution on mobile devices.
    if (max_input_dim > 0) {
      int max_side = std::max(img.cols, img.rows);
      if (max_side > max_input_dim) {
        double scale = static_cast<double>(max_input_dim) / max_side;
        cv::resize(img, img, cv::Size(), scale, scale, cv::INTER_AREA);
      }
    }
    images.push_back(std::move(img));
  }

  cv::Ptr<cv::Stitcher> stitcher =
      cv::Stitcher::create(cv::Stitcher::PANORAMA);
  stitcher->setWarper(cv::makePtr<cv::SphericalWarper>());
  stitcher->setWaveCorrection(true);
  stitcher->setWaveCorrectKind(cv::detail::WAVE_CORRECT_HORIZ);

  cv::Mat panorama;
  cv::Stitcher::Status status = stitcher->stitch(images, panorama);

  // Free input frames immediately to minimize peak RAM usage.
  images.clear();
  images.shrink_to_fit();

  switch (status) {
    case cv::Stitcher::OK:
      break;
    case cv::Stitcher::ERR_NEED_MORE_IMGS:
    case cv::Stitcher::ERR_HOMOGRAPHY_EST_FAIL:
      return STITCH_ERR_NOT_ENOUGH_FEATURES;
    case cv::Stitcher::ERR_CAMERA_PARAMS_ADJUST_FAIL:
      return STITCH_ERR_CAMERA_PARAMS;
    default:
      return STITCH_ERR_NOT_ENOUGH_FEATURES;
  }

  std::vector<int> jpeg_params = {cv::IMWRITE_JPEG_QUALITY, 92};
  if (!cv::imwrite(output_path, panorama, jpeg_params)) {
    return STITCH_ERR_WRITE_FAILED;
  }

  return STITCH_OK;
#endif
}
