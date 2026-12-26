#include "stitcher.h"

#include <algorithm>
#include <cmath>
#include <string>
#include <vector>

#ifdef HAVE_OPENCV
#include <opencv2/features2d.hpp>
#include <opencv2/imgcodecs.hpp>
#include <opencv2/imgproc.hpp>
#include <opencv2/stitching.hpp>
#include <opencv2/stitching/detail/blenders.hpp>
#include <opencv2/stitching/detail/exposure_compensate.hpp>
#include <opencv2/stitching/detail/seam_finders.hpp>
#include <opencv2/stitching/warpers.hpp>
#endif

#ifdef HAVE_OPENCV
namespace {

/// Converts a unit quaternion (x, y, z, w) into a 3x3 CV_32F rotation matrix.
cv::Mat quatToRotMat(double x, double y, double z, double w) {
  const double n = std::sqrt(x * x + y * y + z * z + w * w);
  if (n > 1e-8) {
    x /= n;
    y /= n;
    z /= n;
    w /= n;
  }
  cv::Mat R(3, 3, CV_32F);
  R.at<float>(0, 0) = static_cast<float>(1.0 - 2.0 * (y * y + z * z));
  R.at<float>(0, 1) = static_cast<float>(2.0 * (x * y - z * w));
  R.at<float>(0, 2) = static_cast<float>(2.0 * (x * z + y * w));
  R.at<float>(1, 0) = static_cast<float>(2.0 * (x * y + z * w));
  R.at<float>(1, 1) = static_cast<float>(1.0 - 2.0 * (x * x + z * z));
  R.at<float>(1, 2) = static_cast<float>(2.0 * (y * z - x * w));
  R.at<float>(2, 0) = static_cast<float>(2.0 * (x * z - y * w));
  R.at<float>(2, 1) = static_cast<float>(2.0 * (y * z + x * w));
  R.at<float>(2, 2) = static_cast<float>(1.0 - 2.0 * (x * x + y * y));
  return R;
}

/// Fallback: Directly warps frames onto a sphere using their recorded 3D
/// quaternions and blends them with MultiBandBlender (useful for plain indoor
/// walls where feature-based matching fails).
bool stitchWithQuaternions(
    const std::vector<cv::Mat>& images,
    const double* quaternions,
    cv::Mat& out_panorama) {
  if (images.empty() || quaternions == nullptr) return false;

  const int n = static_cast<int>(images.size());
  const float imgH = static_cast<float>(images[0].rows);
  const float imgW = static_cast<float>(images[0].cols);
  // Estimate focal length from ~68 deg vertical portrait FOV.
  const float focal = imgH / (2.0f * std::tan(68.0f * 0.5f * 3.14159265f / 180.0f));

  cv::Mat K = (cv::Mat_<float>(3, 3) << focal, 0.0f, imgW * 0.5f,
               0.0f, focal, imgH * 0.5f,
               0.0f, 0.0f, 1.0f);

  cv::detail::SphericalWarper warper(focal);
  std::vector<cv::Point> corners(n);
  std::vector<cv::Size> sizes(n);
  std::vector<cv::UMat> warped(n);
  std::vector<cv::UMat> masks(n);

  for (int i = 0; i < n; ++i) {
    cv::Mat R = quatToRotMat(
        quaternions[i * 4 + 0],
        quaternions[i * 4 + 1],
        quaternions[i * 4 + 2],
        quaternions[i * 4 + 3]);

    cv::UMat mask(images[i].size(), CV_8U, cv::Scalar::all(255));
    corners[i] = warper.warp(images[i], K, R, cv::INTER_LINEAR, cv::BORDER_REFLECT, warped[i]);
    warper.warp(mask, K, R, cv::INTER_NEAREST, cv::BORDER_CONSTANT, masks[i]);
    sizes[i] = warped[i].size();
  }

  cv::Ptr<cv::detail::Blender> blender =
      cv::detail::Blender::createDefault(cv::detail::Blender::MULTI_BAND, false);
  blender->prepare(corners, sizes);
  for (int i = 0; i < n; ++i) {
    cv::Mat img_s;
    warped[i].convertTo(img_s, CV_16S);
    blender->feed(img_s, masks[i].getMat(cv::ACCESS_READ), corners[i]);
  }

  cv::Mat result_s, result_mask;
  blender->blend(result_s, result_mask);
  result_s.convertTo(out_panorama, CV_8U);
  return !out_panorama.empty();
}

}  // namespace
#endif

int32_t stitch_sphere_frames(
    const char** frame_paths,
    const double* quaternions,
    int32_t frame_count,
    const char* output_path,
    int32_t max_input_dim) {
  if (frame_paths == nullptr || output_path == nullptr || frame_count < 2) {
    return STITCH_ERR_INVALID_ARGS;
  }

#ifndef HAVE_OPENCV
  (void)quaternions;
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

    // App is locked to portrait mode: if Android CameraX saved raw landscape
    // sensor pixels (width > height), rotate 90° clockwise to upright portrait.
    if (img.cols > img.rows) {
      cv::rotate(img, img, cv::ROTATE_90_CLOCKWISE);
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
  // AKAZE is far more reliable than ORB on indoor rooms & walls.
  stitcher->setFeaturesFinder(cv::AKAZE::create());
  stitcher->setPanoConfidenceThresh(0.65);
  stitcher->setCompositingResol(cv::Stitcher::ORIG_RESOL);
  stitcher->setWarper(cv::makePtr<cv::SphericalWarper>());
  stitcher->setExposureCompensator(
      cv::makePtr<cv::detail::BlocksGainCompensator>());
  stitcher->setSeamFinder(
      cv::makePtr<cv::detail::GraphCutSeamFinder>(
          cv::detail::GraphCutSeamFinderBase::COST_COLOR));
  stitcher->setBlender(
      cv::detail::Blender::createDefault(cv::detail::Blender::MULTI_BAND, false));

  const bool useWaveCorrection = frame_count >= 5;
  stitcher->setWaveCorrection(useWaveCorrection);
  if (useWaveCorrection) {
    stitcher->setWaveCorrectKind(cv::detail::WAVE_CORRECT_HORIZ);
  }

  cv::Mat panorama;
  cv::Stitcher::Status status = stitcher->stitch(images, panorama);

  if (status != cv::Stitcher::OK) {
    // Fallback to quaternion-seeded spherical warping if feature matching fails.
    if (quaternions == nullptr ||
        !stitchWithQuaternions(images, quaternions, panorama)) {
      images.clear();
      images.shrink_to_fit();
      switch (status) {
        case cv::Stitcher::ERR_NEED_MORE_IMGS:
        case cv::Stitcher::ERR_HOMOGRAPHY_EST_FAIL:
          return STITCH_ERR_NOT_ENOUGH_FEATURES;
        case cv::Stitcher::ERR_CAMERA_PARAMS_ADJUST_FAIL:
          return STITCH_ERR_CAMERA_PARAMS;
        default:
          return STITCH_ERR_NOT_ENOUGH_FEATURES;
      }
    }
  }

  // Free input frames immediately to minimize peak RAM usage.
  images.clear();
  images.shrink_to_fit();

  // Auto-crop empty pure-black outer margins so partial panoramas look clean.
  cv::Mat gray;
  cv::cvtColor(panorama, gray, cv::COLOR_BGR2GRAY);
  cv::Mat nonZero;
  cv::findNonZero(gray > 2, nonZero);
  if (!nonZero.empty()) {
    cv::Rect bounds = cv::boundingRect(nonZero);
    if (bounds.width > 64 && bounds.height > 64) {
      panorama = panorama(bounds).clone();
    }
  }

  std::vector<int> jpeg_params = {cv::IMWRITE_JPEG_QUALITY, 98};
  if (!cv::imwrite(output_path, panorama, jpeg_params)) {
    return STITCH_ERR_WRITE_FAILED;
  }

  return STITCH_OK;
#endif
}
