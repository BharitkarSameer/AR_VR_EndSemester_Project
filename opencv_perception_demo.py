#!/usr/bin/env python3
"""
OpenCV Autonomous Vehicle Perception & Control Test Suite.
Generates synthetic highway camera frames, extracts lane boundaries using
Inverse Perspective Mapping (IPM) & Color Thresholding, calculates lateral
displacement, and visualizes closed-loop PID steering corrections.
"""

import cv2
import numpy as np

def generate_test_frame(curvature=0.0, car_offset=0.0, obstacle=False):
    """Creates a realistic synthetic front-camera road image."""
    h, w = 360, 480
    frame = np.zeros((h, w, 3), dtype=np.uint8)

    # Sky
    frame[:int(h*0.48), :] = [190, 160, 110]
    # Landscape
    frame[int(h*0.48):, :] = [40, 85, 35]

    # Road surface trapezoid
    road = np.array([
        [w * 0.40, h * 0.48],
        [w * 0.60, h * 0.48],
        [w * 0.95, h],
        [w * 0.05, h]
    ], np.int32)
    cv2.fillPoly(frame, [road], [50, 50, 50])

    # Left solid white line
    p_left_top = (int(w * 0.42 + curvature), int(h * 0.48))
    p_left_bot = (int(w * 0.12 + car_offset), h)
    cv2.line(frame, p_left_top, p_left_bot, (255, 255, 255), 5)

    # Right solid white line
    p_right_top = (int(w * 0.58 + curvature), int(h * 0.48))
    p_right_bot = (int(w * 0.88 + car_offset), h)
    cv2.line(frame, p_right_top, p_right_bot, (255, 255, 255), 5)

    # Center dashed yellow line
    p_c_top = (int(w * 0.50 + curvature * 0.5), int(h * 0.48))
    p_c_bot = (int(w * 0.50 + car_offset), h)
    for i in range(6):
        t1 = i / 6.0
        t2 = (i + 0.5) / 6.0
        p1 = (int(p_c_top[0] + t1 * (p_c_bot[0] - p_c_top[0])), int(p_c_top[1] + t1 * (p_c_bot[1] - p_c_top[1])))
        p2 = (int(p_c_top[0] + t2 * (p_c_bot[0] - p_c_top[0])), int(p_c_top[1] + t2 * (p_c_bot[1] - p_c_top[1])))
        cv2.line(frame, p1, p2, (0, 215, 255), 4)

    # Optional obstacle box (e.g. stopped vehicle or debris)
    if obstacle:
        cv2.rectangle(frame, (int(w*0.46), int(h*0.52)), (int(w*0.54), int(h*0.62)), (30, 30, 200), -1)

    return frame

class VisualLaneTracker:
    def __init__(self, w=480, h=360):
        self.w = w
        self.h = h

        src = np.float32([
            [w * 0.38, h * 0.50],
            [w * 0.62, h * 0.50],
            [w * 0.90, h * 0.95],
            [w * 0.10, h * 0.95]
        ])
        dst = np.float32([
            [w * 0.20, 0],
            [w * 0.80, 0],
            [w * 0.80, h],
            [w * 0.20, h]
        ])
        self.M = cv2.getPerspectiveTransform(src, dst)
        self.M_inv = cv2.getPerspectiveTransform(dst, src)

    def analyze(self, frame):
        # 1. Perspective Transform
        warped = cv2.warpPerspective(frame, self.M, (self.w, self.h))

        # 2. Color Thresholding
        hsv = cv2.cvtColor(warped, cv2.COLOR_BGR2HSV)
        mask_w = cv2.inRange(hsv, np.array([0, 0, 180]), np.array([180, 40, 255]))
        mask_y = cv2.inRange(hsv, np.array([15, 70, 90]), np.array([35, 255, 255]))
        combined = cv2.bitwise_or(mask_w, mask_y)

        # 3. Sliding Window / Histogram Peak Finding
        hist = np.sum(combined[self.h // 2:, :], axis=0)
        mid = self.w // 2
        l_peak = np.argmax(hist[:mid])
        r_peak = np.argmax(hist[mid:]) + mid

        lane_center = (l_peak + r_peak) / 2.0 if (hist[l_peak] > 200 and hist[r_peak] > 200) else mid
        error_px = mid - lane_center

        # Visual overlay
        debug_canvas = frame.copy()
        cv2.putText(debug_canvas, f"Lane Deviation: {error_px:.1f} px", (20, 35),
                    cv2.FONT_HERSHEY_SIMPLEX, 0.7, (0, 255, 0), 2)
        cv2.putText(debug_canvas, f"Steering Req: {-error_px * 0.008:.2f} rad", (20, 65),
                    cv2.FONT_HERSHEY_SIMPLEX, 0.7, (0, 255, 255), 2)

        # Draw target vector
        cv2.arrowedLine(debug_canvas, (mid, self.h - 20), (int(mid - error_px * 0.8), self.h - 70), (0, 0, 255), 3)

        return error_px, debug_canvas, warped, combined

if __name__ == "__main__":
    tracker = VisualLaneTracker()
    test_img = generate_test_frame(curvature=20, car_offset=-25, obstacle=False)
    err, debug_out, warped, mask = tracker.analyze(test_img)

    cv2.imwrite("artifacts/file_generation/ttl=63d/output/opencv_lane_detection_preview.png", debug_out)
    print(f"Test frame processed: Error = {err:.2f}px. Preview saved to output.")