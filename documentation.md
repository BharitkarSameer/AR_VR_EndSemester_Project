# VR Self-Driving Car Simulator

Project documentation. Authors: Yash Bhutada and Sameer Bharitkar.

This file describes the demo that was built: the files, how they connect, the driving logic, and how that demo lines up with the original brief. The brief asked for a virtual car on a simulated road, with lane detection, traffic signals, pedestrians, obstacles, autonomous braking, and path planning. The written report is the separate Word file. This document is the project reference.

This project shows a car driving itself around a closed oval, sharing the road with other vehicles, changing lanes to pass slower traffic, and optionally stopping for a traffic signal, a barrier, or people crossing at the exit. A Python program decides where every car is. Godot only draws the world and plays the result. Blender was used to build the road mesh that Godot displays.

The working folder is:

`C:\Users\SAMEER BHARITKAR\Documents\VR_Autonomous_Vehicle\autonomous-vehicle`

---

## 1. What the project is

The demo is a closed-loop society road: an oval with two lanes, a lake filling the middle, numbered buildings around the outside, an exit road on the east side, moving clouds, birds, and ten cars. One car is the player car, called the ego vehicle. The other nine are traffic.

The ego car stays in the right lane, follows a slower car when it has to, and moves into the left lane to overtake when that lane is free. After the pass it merges back. Indicators light on the matching side of the car. A chase camera sits behind the car so the drive can be watched on a normal monitor. A cockpit with a steering wheel can be shown with a key. A headset path exists through OpenXR, but the demo is meant to run on the desktop when no headset is connected.

A traffic signal stands over the east straight, next to the exit. It does nothing until a button is pressed. With the signal off, traffic behaves exactly as the original autopilot. With the signal on, the light cycles green, yellow, and red, and cars queue in their own lanes instead of driving through one another.

Two more buttons use the same idea. **Enable obstacle** places a stopped barrier in the right lane on the west straight. Every car treats it as a vehicle with speed 0 and brakes for it. Your car overtakes it when the left lane is free. The other right-lane cars do the same, one at a time: they move left, pass the barrier, and return to the right lane. The barrier stays on the road. They only remain stopped while the left lane is busy. **Enable pedestrians** shows two people waiting on the sidewalk at the exit. They step into the road only while the signal is red. Cars brake and wait until both have left the asphalt, including if the light turns green before they finish. With either button off, that feature is absent and the previous driving is unchanged.

Nothing in the running demo uses a trained neural network, a real camera, or a physics engine to move the cars. The motion is kinematic: each car has a distance along the oval and a lane offset, and those two numbers are turned into a position every frame. That choice is deliberate. Early attempts to use PyBullet as a physics world failed on this Windows machine, and a kinematic controller made the overtake behavior reliable enough to demonstrate.

---

## 2. Tools and why each one is here

| Tool | Version or setup used | Role in this project |
| --- | --- | --- |
| Python | 3.11, conda environment `vr_av` | Runs the autopilot. System Python on the machine is 3.13, which was not used for the demo. |
| Anaconda | `C:\anaconda3` | Creates and activates `vr_av`. |
| NumPy | installed in `vr_av` | Used by the OpenCV lane-image generator. |
| OpenCV (`opencv-python`) | installed in `vr_av` | Draws a small synthetic front-camera road image and encodes it as JPEG. |
| Godot Engine | 4.7.2 stable, `C:\Users\SAMEER BHARITKAR\Documents\Godot\Godot_v4.7.2-stable_win64.exe` | 3D window, cars, scenery, HUD, audio, optional VR. |
| Blender | scripting tab, `bpy` | Builds the asphalt oval and exports `track_environment.glb`. `bpy` is Blender’s library. It is not installed with pip. |
| glTF / GLB | binary glTF | Format shared by Blender, the car models, and Godot. |
| Kenney car models | CC0 GLB files in `cars/` | Visible sedan, SUV, taxi, police car, and van. |
| OpenXR | enabled in `project.godot` | Headset path. Without a headset Godot shows an alert, then the desktop camera runs. |
| UDP sockets | Python `socket`, Godot `PacketPeerUDP` | The only link between the brain and the picture. |
| JSON | both sides | The packet format. |
| FFmpeg | optional, must be on PATH | Turns a recorded PNG sequence into `demo_lap.mp4`. |
| Git | local repository | Version history. `.godot/` is ignored. |
| Windows command prompt | `run_demo.bat` | Starts the conda server and the Godot game window together. |

PyBullet was investigated and then left out of the running server. `pip install pybullet` on Windows tried to compile from source and failed because the Windows SDK headers were missing (`Cannot open include file: 'string.h'`). A conda-forge build of PyBullet can be installed, but `simulation_server.py` does not import it. Cars are not rigid bodies.

Godot’s project file still lists Jolt as the 3D physics engine. The cars never use it. Their transforms are set directly from the network packet.

---

## 3. How to run it

Double-click `run_demo.bat`, or do the two steps by hand.

The batch file does three things:

1. Opens a command window, activates conda `vr_av`, changes to the project folder, and runs `python simulation_server.py`.
2. Waits two seconds so the server is listening.
3. Starts Godot with `--path` set to the project and without `--editor`, so the driving window opens directly instead of the project manager.

The server window must stay open. Closing the Godot window does not stop Python. Stop the server with Ctrl+C.

If Godot is opened from the editor instead, press Play on `main.tscn`. The first time, OpenXR may show an alert because no headset is present. Click OK. The desktop view then runs.

If the driving window says it is waiting for the autopilot, the Python process is not running or it is not the updated `simulation_server.py`.

Environment that matches this project:

```text
conda create -n vr_av python=3.11
conda activate vr_av
pip install opencv-python numpy
```

PyBullet is not required for the current demo.

---

## 4. Architecture

```text
Blender script  --->  track_environment.glb  --->  Godot scene
Kenney GLB cars -------------------------------->  Godot scene

simulation_server.py  --UDP JSON :4243-->  godot_vr_cockpit.gd
godot_vr_cockpit.gd   --UDP JSON :4242-->  simulation_server.py
```

### Flow diagrams

The road mesh and the car models are prepared once. After that, Python decides the motion and Godot only draws it.

```mermaid
flowchart LR
  subgraph once [Built once]
    blender[Blender track script]
    glb[track_environment.glb]
    cars[Kenney car GLBs]
    blender --> glb
  end

  subgraph run [Every time you start the demo]
    bat[run_demo.bat]
    py[simulation_server.py]
    gd[Godot main.tscn and godot_vr_cockpit.gd]
    bat --> py
    bat --> gd
  end

  glb --> gd
  cars --> gd
  py -->|"UDP 4243: positions, signal, barrier, people, lane image"| gd
  gd -->|"UDP 4242: signal, obstacle, pedestrian buttons, manual drive"| py
```

Python listens on port 4242. Godot listens on port 4243. Both use `127.0.0.1`.

One autopilot step, about 60 times a second:

```mermaid
flowchart TD
  start[Read buttons from Godot] --> sig{Signal button on?}
  sig -->|yes| cycle[Advance green, yellow, or red]
  sig -->|no| ped
  cycle --> ped{Pedestrian button on and light is red?}
  ped -->|yes| walk[Walk the two people across the exit]
  ped -->|no| ego
  walk --> ego[Update the ego car]
  ego --> npc[Update the other cars]
  npc --> move[Move every car by speed times dt along the oval]
  move --> lane[Redraw the OpenCV lane picture about 5 times a second]
  lane --> send[Send one JSON packet to Godot]
  send --> start
```

The barrier does not move. If its button is off, cars ignore it. If it is on, a right-lane car brakes, and the car directly behind it may move left, pass, and return.

How the ego car chooses a lane. Distances are metres ahead along the oval.

```mermaid
flowchart TD
  keep[Lane keep at 15 m/s] --> see{Slower car in the right lane inside 28 m?}
  see -->|no| keep
  see -->|yes| clear{Left lane clear, no red or yellow light within 45 m, nobody on the crossing within 40 m?}
  clear -->|no| follow[Stay right and match the car ahead, not below 7 m/s]
  clear -->|yes| pass[Overtake at 18.5 m/s, left indicator]
  pass --> done{8 to 35 m in front, and right lane clear?}
  done -->|yes| merge[Merge right at 16 m/s]
  done -->|no| stuck{More than 5 s and left lane blocked?}
  stuck -->|yes| merge
  stuck -->|no| pass
  merge --> back{Back in the right lane?}
  back -->|yes| keep
  back -->|no| merge
```

A yellow or red light within 48 m, or a person on the crossing within 32 m, cancels a pass that has already started.

What Godot does with each packet:

```mermaid
flowchart LR
  packet[JSON packet] --> cars[Place each car and aim it 8 m ahead]
  packet --> lamps[Light the signal colour]
  packet --> bar[Show or hide the barrier]
  packet --> people[Move the two pedestrians]
  packet --> hud[Update speed, mode, and the lane-camera corner]
  keys[C, N, R, Space, mouse] --> view[Cockpit, night, lap recording, manual drive]
```

There are two programs and one shared file format.

**Python owns the world state.** It stores every car, advances them at 60 steps per second, decides lane changes, applies the traffic light, builds a preview path, and builds the small lane picture.

**Godot owns the picture and the input.** It loads the road, builds the lake, buildings, clouds, birds, and signal, places car meshes where Python says they are, and draws the HUD. It does not decide speed or lane.

**UDP is the bus.** Both processes use `127.0.0.1`.

| Direction | Port | What is sent |
| --- | --- | --- |
| Python listens | 4242 | Button and keyboard commands from Godot |
| Godot listens | 4243 | The full traffic snapshot from Python |

UDP was chosen because a dropped packet does not stall the demo. The next packet, about 16 ms later, replaces it. Godot does not open a connection that Python must accept. If Godot is closed, Windows can answer a UDP send with ICMP “port unreachable.” Python catches that as `ConnectionResetError` and keeps running instead of printing a stream of `WinError 10054`.

One command packet is small JSON, for example:

```json
{"signal_enabled": true, "obstacle_enabled": false, "pedestrian_enabled": true}
```

```json
{"manual_override": true, "steer": -1.0, "throttle": 1.0}
```

One telemetry packet looks like this in structure:

```json
{
  "player": {
    "id": "ego",
    "model": "sedan",
    "pos": [x, 0.0, z],
    "look": [x2, 0.0, z2],
    "speed_kph": 54.0,
    "steer_deg": 12.0,
    "mode": "LANE_KEEP",
    "blinker": "",
    "ego": true
  },
  "npcs": [ ],
  "path": [[x, 0.08, z], "... 28 points"],
  "lane_jpeg": "<base64 JPEG>",
  "signal": {"enabled": false, "state": "off"},
  "obstacle": {"enabled": false, "pos": [x, 0.0, z], "look": [x2, 0.0, z2]},
  "pedestrians": {
    "enabled": false,
    "people": [{"id": "ped0", "pos": [46.5, 0.0, -3.4], "look": [45.5, 0.0, -3.4], "on_road": false, "walking": false}]
  },
  "timestamp": 0.0
}
```

`pos` is where the car stands. `look` is a point 8 meters ahead along the track. Godot calls `look_at` on that point, which is how the mesh faces the direction of travel. Godot’s `Node3D.look_at` treats local negative Z as forward.

The server loop in `AutopilotWorld.run` is:

1. `poll_godot` — read every waiting command.
2. `step_signal` — advance the light if it is enabled.
3. `step_pedestrians` — walk the crossing only on red, and only if that button is on.
4. `step_ego` — autopilot or manual control for the player car.
5. `step_npcs` — follow the car ahead, then obey the light, the barrier, and the crossing.
6. `integrate` — move every car forward by `speed * dt` and wrap around the oval. The barrier stays fixed.
7. `update_lane_view` — refresh the JPEG at 5 Hz.
8. `broadcast` — send one JSON packet.

The loop targets 60 Hz. If the last step was sooner than 1/60 of a second, it sleeps one millisecond and tries again.

---

## 5. Files

### 5.1 Files that make the demo run

| File | What it is |
| --- | --- |
| `simulation_server.py` | Autopilot, traffic, signal, lane JPEG, UDP server. About 420 lines. |
| `opencv_perception_demo.py` | Synthetic road image, plus a separate lane-tracker class used if the file is run by itself. |
| `godot_vr_cockpit.gd` | The whole renderer, scenery, HUD, audio, recording, and signal visuals. About 1,160 lines. Attached to the root of `main.tscn`. |
| `main.tscn` | Godot scene: sky, sun, track instance, desktop camera, OpenXR origin and controllers. |
| `project.godot` | Project name `Autonomous_Vehicle`, Godot 4.7, Forward Plus, Jolt, D3D12, OpenXR on, main scene `main.tscn`. |
| `track_environment.glb` | The oval mesh shown in the scene. Produced from Blender. |
| `track_environment.glb.import` | Godot’s import settings for that mesh. |
| `cars/sedan.glb` | Ego car, and also npc4. |
| `cars/suv.glb` | npc0 and npc5. |
| `cars/taxi.glb` | npc1 and npc6. |
| `cars/police.glb` | npc2 and npc8. |
| `cars/van.glb` | npc3 and npc7. |
| `cars/*.glb.import` | Godot import sidecars. The imported scenes live under `.godot/imported/` after the editor imports them. |
| `run_demo.bat` | One-click start of conda plus the Godot window. |
| `blender_track_generator.py` | Run inside Blender only. Not part of the live loop. |
| `openxr_action_map.tres` | OpenXR action map shipped with the Godot project. |
| `icon.svg` | Project icon. |

### 5.2 Files Godot creates or ignores

| File | What it is |
| --- | --- |
| `.godot/` | Imported assets, shader cache, editor state. Listed in `.gitignore`. Safe to delete; Godot rebuilds it. |
| `godot_vr_cockpit.gd.uid` | Godot 4 resource id for the script. |
| `.gitignore` | Ignores `.godot/` and `/android/`. |
| `.gitattributes`, `.editorconfig` | Editor and line-ending defaults from the Godot project template. |
| `demo_frames/` | Created only while R is recording. PNG frames at 15 fps. Deleted after a successful FFmpeg encode. |
| `demo_lap.mp4` | Created next to the project when FFmpeg succeeds. |

`New Text Document.txt` in the project folder is not part of the demo.

---

## 6. The road model

### 6.1 What Blender builds

`blender_track_generator.py` is a Blender Python script. Open Blender, open the Scripting workspace, load the file, and run it. It is not executed by `python simulation_server.py`.

`clean_scene` deletes existing meshes so a rerun starts empty.

Three materials are created with Principled BSDF nodes:

- `Road_Asphalt`: dark gray `(0.08, 0.08, 0.08)`, roughness 0.85.
- `Lane_Yellow`: yellow `(1.0, 0.75, 0.05)`, roughness 0.4.
- `Lane_White`: near-white, roughness 0.4. The white material is defined. The center stripe is the part the script actually builds.

`build_curved_track(radius=45.0, width=8.0, segments=128)` walks a full circle of 128 samples. For angles `0` to `pi` the centerline is shifted by `+straight_len/2` on Z. For the other half it is shifted by `-straight_len/2`. `straight_len` is 50. That is the usual stadium trick: two semicircles whose centers are pulled apart, which leaves two straight sections between them. The road is 8 meters wide. Each sample places a left and right edge vertex using the 2D normal of the tangent, then each pair of samples becomes a quad. The mesh object is named `RoadTrack-col` because a `-col` suffix is a Godot convention for generating a collider. The demo never drives on that collider. The name is leftover from the original plan to let physics cars sit on the mesh.

`_build_center_markings` adds short raised quads, 18 cm wide and 2 cm above the road, on every other sample, as a dashed center line. Those faces use the yellow material. The comment in the script says the stripe is there so a camera pipeline could see it. The live demo does not photograph this mesh.

`export_gltf` writes a binary glTF with `export_yup=True`, which matches Godot’s Y-up axis. In the current file the call at the bottom is commented out:

```python
clean_scene()
build_curved_track()
# export_gltf("track_environment.glb")
```

So running the script rebuilds the mesh inside Blender and does not overwrite the GLB unless that line is enabled. The GLB already in the project is the one Godot instances.

### 6.2 Why the Python path does not copy the Blender numbers

The Blender generator uses radius 45 m and a 50 m straight. After the mesh was imported, the visible oval was measured and the controller was fitted to the mesh that actually appears in Godot:

| Quantity | Value used by the autopilot | Meaning |
| --- | --- | --- |
| `TRACK_RADIUS` | 40.15 m | Centerline radius of each curved end. |
| `TRACK_STRAIGHT` | 45 m | Length of each straight. |
| `HALF_STRAIGHT` | 22.5 m | Half of one straight. Used to place the straights on Z. |
| `LANE_RIGHT` | +2.05 m | Outer lane, to the right of the direction of travel. |
| `LANE_LEFT` | −2.05 m | Inner lane, toward the lake. |
| `PERIMETER` | `2πR + 2L` ≈ 342.3 m | One full lap along the centerline. |

Godot’s recording constant `LAP_METERS` is 342, the same lap rounded for the “record one lap” feature.

An earlier controller moved cars by angle only. On a circle that works. On this oval the two straights are 45 m of road that an angle does not include, so at each end of a straight the car jumped about 45 m. That was the bug where a car vanished and reappeared far ahead. `track_frame` fixes it by taking arc length in meters.

### 6.3 `track_frame`: one number becomes a pose

A car’s progress is a single scalar `t` in meters, wrapped with modulo `PERIMETER`. `track_frame(s)` splits the loop into four pieces:

1. **Upper curve**, `0 ≤ s < πR`. Angle `θ = s / R`.  
   `x = R cos θ`, `z = 22.5 + R sin θ`.  
   Forward is `(-sin θ, cos θ)`.

2. **West straight**, the next 45 m.  
   `x = −R`, `z` goes from `+22.5` to `−22.5`.  
   Forward is `(0, −1)`, so the car travels toward negative Z.

3. **Lower curve**, the next `πR` meters.  
   Angle continues from `π`.  
   `x = R cos θ`, `z = −22.5 + R sin θ`.

4. **East straight**, the last 45 m.  
   `x = +R` (about `+40.15`), `z` goes from `−22.5` to `+22.5`.  
   Forward is `(0, +1)`. This is the straight beside the exit, and it is where the signal sits.

The function also returns a right vector `(tz, −tx)`. Positive lane offset is to the right of travel, which on the east straight is toward positive X, the outside of the oval. Negative lane offset is toward the infield lake.

`track_pose(s, lane)` returns:

- `pos = centerline + right * lane`
- `look = pos + forward * 8`

Height is always 0 in the packet. Godot places the mesh at `CAR_Y = 0`.

`fwd_m(from_s, to_s)` is the forward distance along the loop, wrapping at the perimeter. Every “who is ahead” test uses this, so a car just before the start line still sees a car just after it.

---

## 7. The cars and the autopilot

### 7.1 Who is on the road

`Car` stores identity, model name, arc position `t`, lane offset, current speed, cruise speed, whether it is the ego, autopilot mode, blinker string, the id of the car being passed, steering angle, and how long the current mode has lasted.

Speeds inside Python are meters per second. The packet converts with `speed * 3.6` and sends km/h.

| Id | Model | Start `t` (m) | Lane | Cruise |
| --- | --- | --- | --- | --- |
| ego | sedan | 8 | right (+2.05) | 15.0 m/s, 54 km/h |
| npc0 | suv | 70 | right | 8.2 m/s |
| npc1 | taxi | 165 | right | 8.6 m/s |
| npc2 | police | 240 | left | 13.5 m/s |
| npc3 | van | 300 | right | 8.0 m/s |
| npc4 | sedan | 118 | left | 11.2 m/s |
| npc5 | suv | 205 | right | 9.0 m/s |
| npc6 | taxi | 42 | left | 12.4 m/s |
| npc7 | van | 140 | right | 8.4 m/s |
| npc8 | police | 278 | left | 10.8 m/s |

The ego is faster than the right-lane traffic on purpose, so it keeps catching cars and overtaking them. Left-lane cars are faster than right-lane cars so the passing lane is not permanently blocked, but they are still slow enough that a bad overtake can be refused.

For ordinary moving traffic, NPC cars do not change lanes. They only speed up and slow down, and only the ego has the three-mode overtake state machine. The barrier is the exception, described in section 8.5: a right-lane NPC may move left just long enough to pass that stopped object, then it returns to the lane it started in. It does not overtake a moving car.

### 7.2 Finding another car

`closest_ahead(car, lane, max_m)` scans every other car. A car counts only if its lane is within 1.15 m of the lane being tested. The lanes are 4.1 m apart, so a car in the other lane is ignored. Among the remaining cars it keeps the smallest forward distance that is greater than 1.5 m and less than `max_m`. The 1.5 m floor avoids treating a car that is already overlapping as a lead.

`lane_clear(car, lane, back_m, fwd_m_lim)` returns false if any car in that lane is closer than `fwd_m_lim` ahead or closer than `back_m` behind. That is the gap check before a lane change.

### 7.3 Ego state machine

Modes are `LANE_KEEP`, `OVERTAKE`, `MERGE_RIGHT`, and `MANUAL`.

**Lane keep**

- Blinker off, cruise 15 m/s.
- Look for a lead in the right lane within 34 m.
- Start an overtake only when all of these are true:
  - a lead exists and is closer than 28 m,
  - that lead is at least 1 m/s slower than the ego cruise,
  - the left lane has 8 m clear behind and 20 m clear ahead,
  - the signal is off, or it is green, or the stop line is at least 45 m away.
- If a lead is inside 16 m but an overtake is not allowed, match that lead’s speed, but do not go below 7 m/s. The ego closes the gap and then follows.

**Overtake**

- Cruise rises to 18.5 m/s.
- Blinker is `"left"`.
- Lane target becomes the left lane. The actual lane value is eased toward that target with a lerp, so the car slides across instead of jumping.
- `gap_ahead` is the forward distance from the car being passed to the ego. Once the ego is in front, this number is small.
- Merge back to the right when the ego is actually in the left lane (`lane` within 0.8 m of `LANE_LEFT`), the passed car is between 8 m and 35 m behind, and the right lane has 6 m behind and 12 m ahead clear.
- Abort if the attempt has lasted more than 5 seconds, the target is still more than 40 m ahead, and the left lane itself has a slower car inside 12 m. The ego then merges right and gives up that pass. This was added after a run where the ego matched a left-lane car’s speed and sat beside it instead of finishing the pass.

**Merge right**

- Cruise 16 m/s, blinker `"right"`, lane target back to the right lane.
- When the lane offset is within 0.25 m of `LANE_RIGHT`, the mode returns to lane keep and the blinker clears.

**Shared motion after the mode choice**

- Lane is lerped toward the target at a rate of `2.8 * dt`.
- Speed is lerped toward cruise at a rate of `1.4 * dt`.
- If some car is within 6 m ahead in almost the same lane (lane difference under 0.7 m), speed is capped near that car’s speed, with a floor of 4 m/s. This is a last-moment overlap brake, not the normal following logic.
- `apply_signal` runs last and can cut the speed further. In manual mode the function returns before this, so the keyboard is not forced to stop at the light.

**Manual**

Space toggles autonomy. While disengaged, Godot sends `manual_override`, `steer`, and `throttle` every frame. W or Up sets throttle to 1, which maps to a cruise of 14 m/s capped at 22 m/s. A/D or Left/Right add ±4.5 m/s of lane change, clamped to ±3.1 m so the car cannot leave the roadway entirely. Blinker is cleared.

### 7.4 NPC motion

Each NPC remembers `home_lane`, the lane it was created in.

For each NPC:

- Find the closest car ahead in the same lane within 22 m.
- If that car is inside 16 m, desired speed becomes `lead.speed - 0.5`. A car that is currently going around the barrier does not use the barrier itself as that lead, or it would brake into the object it is passing.
- Speed lerps toward that value, but not below 5.5 m/s, unless a later override for the signal, the barrier, or the crossing sets the speed to zero.
- Lane stays on `home_lane`, except during the barrier pass in section 8.5.

The 5.5 m/s floor keeps ordinary traffic moving. The signal, the barrier queue, and the crossing are allowed to break that floor because they write `car.speed` after the lerp. When the reason for the stop is gone, the floor is in force again and a stopped car accelerates back to its cruise.

### 7.5 Integration and the steering number

`integrate` does `t = (t + speed * dt) mod PERIMETER` for every car, including the ego. There is no acceleration model beyond the lerp, no tire model, and no collision response. Separation is done by not choosing a speed that closes the gap.

The steering angle sent to the wheel is visual. It is not fed back into the path.

- Lateral rate is how fast `lane` changed this frame, times 40, so a lane change turns the wheel.
- Curvature is the change in forward direction between `t` and `t + 8` meters, converted to degrees and scaled by 3.5, so the wheel turns on the bends.
- The sum is clamped to ±180 degrees.

The cyan path on the road is the same idea drawn in space. `path_preview` samples 28 points, every 3 m, and blends from the current lane toward the left lane during an overtake, or toward the right lane otherwise. Godot draws those points as a transparent triangle strip 1.9 m wide.

---

## 8. The traffic signal

### 8.1 Where it is

`SIGNAL_S` is the arc length of the middle of the east straight:

```text
SIGNAL_S = (2πR + TRACK_STRAIGHT) + HALF_STRAIGHT
```

`2πR + TRACK_STRAIGHT` is the start of the east straight. Adding half a straight lands on `z = 0`, `x ≈ 40.15`, which is the point where the exit road leaves the oval. Cars approach that point heading +Z, so they see the signal ahead of them as they drive toward positive Z.

### 8.2 The button

The signal starts disabled. `signal_enabled` is false and `signal_state` is `"off"`. Cars never enter the stopping code.

The Godot buttons read **Enable signal**, **Enable obstacle**, and **Enable pedestrians**. A click flips that one flag. The signal click also shows or hides the stop line. Every 0.5 s Godot sends all three flags together, so a server that was restarted still learns the button state. Python only resets the signal cycle when `signal_enabled` actually changes, so the repeat does not restart the timer. Changing the obstacle or the pedestrians does not reset the light.

When the flag turns on, the state becomes `"green"` and the timer starts at 0. When it turns off, the state becomes `"off"` and the next frames let every car accelerate back to its normal cruise.

### 8.3 The cycle

Only while enabled:

| State | Duration | What cars do |
| --- | --- | --- |
| Green | 12 s | `apply_signal` returns immediately. Normal driving and overtakes. |
| Yellow | 3 s | Cars that are still far begin to stop. A car already within 14 m of the line, with nobody waiting in front of it, is allowed to clear. |
| Red | 9 s | Cars within 55 m queue. |
| then green | | The cycle repeats until the button is turned off. |

`step_signal` adds `dt` and, on each threshold, switches state and zeroes the timer.

### 8.4 How a queue is formed

The first version stopped every car at the same distance in front of the line. They all drove to that one arc position and overlapped. The current rule is per car and per lane.

`apply_signal` ignores the car when the light is off, when the light is green, or when the line is more than 55 m ahead.

`queue_lead` finds the nearest car that is:

- in the same lane, within 1.35 m of lane offset,
- strictly ahead, at least 0.25 m,
- still on this side of the stop line (`ahead < distance_to_signal - 0.5`).

A car that has already passed the line is almost a full lap ahead in `fwd_m`, so it is not treated as someone to wait behind.

If nobody is waiting in front:

- on yellow, and the line is inside 14 m, keep going,
- otherwise `_hold_short` brings speed down so the car stops about 9 m before the line. Approach speed is `(distance - 9) * 0.45`.

If someone is waiting in front:

- inside 6.8 m, speed is 0,
- inside 8 m, speed matches the leader if the leader is still rolling, otherwise 0,
- farther than 8 m, speed is limited by how much gap is left, and also by a little more than the leader’s speed, so the follower cannot arrive faster than the car it is following.

Each lane has its own queue because of the lane test. Two lines can stand side by side at the exit.

Within 48 m of a yellow or red light, if the ego is mid-overtake, the mode is put back to lane keep and the lane target becomes whichever lane the car is already closer to. That stops it from sliding sideways through the queue. A new overtake is also refused inside 45 m by the `light_ahead` check in lane keep. The same hold is used when a pedestrian is on the road and the crosswalk is inside 32 m. With the signal off, and with nobody on the road, those checks do not run.

### 8.5 Obstacle

`OBSTACLE_S` is the middle of the west straight, opposite the exit, so the barrier and the signal can both be on without sitting on top of each other. The button defaults to off. Turning it on adds a `Car` with id `obstacle`, speed 0, and the right-lane offset. Turning it off removes that car. If the ego was in the middle of passing it, the mode returns to lane keep.

`integrate` does not advance this car. It is left out of the NPC list in the packet so Godot does not draw a second van. Godot draws an orange-and-white barrier from the `obstacle` field and hides it when `enabled` is false.

Braking uses the same queue as the light, and only for vehicles still in the right lane who are not already committed to a pass:

- Inside 42 m, the first car stops about 8 m short of the barrier.
- A following car stops about 8 m behind the car in front, so the right lane forms a line instead of a pile.
- The left lane is not stopped. Those cars drive past.
- If the ego is already in `OVERTAKE`, this brake does not pull it back into the barrier. The normal pass finishes and it merges right once it is ahead.
- If the left lane is blocked, the ego does not start the pass. `apply_obstacle` then stops it behind the barrier. The usual “do not go slower than 7 m/s” follow rule is skipped for this one lead, which is what lets the car actually reach 0.

Going around the barrier, without removing it:

The first version of this feature left every right-lane NPC stopped until the obstacle button was turned off. That was the bug. The current rule lets them pass while the barrier stays in place. `_update_obstacle_pass` and `_obstacle_lane_target` do it. A car is stored in `obstacle_passers` only when all of these are true:

- The obstacle button is on.
- The car’s `home_lane` is the right lane. Left-lane traffic never detours.
- The nearest vehicle ahead in the right lane, within 26 m, is the barrier itself. Cars further back in the queue wait. They do not all swing left together.
- The left lane has 7 m clear behind and 16 m clear ahead.

While a car is in that set, `apply_obstacle` does not brake it. Its lane eases toward the left lane. After it is more than 9 m past the barrier, the target lane becomes its home lane again. It leaves the set once it is between 11 m and 60 m past the barrier and its lane is within 0.35 m of the right lane. Turning the obstacle off clears the set, and every NPC eases back to the lane it was created in.

That is the autonomous-braking behavior for an obstacle: slow with the gap, wait if the left lane is busy, and go around the barrier when a gap opens. The barrier stays on the road.

### 8.6 Pedestrians

Two people, `ped0` and `ped1`, stand on the outer sidewalk of the east straight, near the stop line (`z` about −3.4 and −4.8, `x` 46.5). Godot draws a simple body, head, and legs and hides them until the button is on.

They walk only when both of these are true: the pedestrian button is on, and the signal button is on and currently red. `ped0` starts 0.4 s into the red. `ped1` starts 2.2 s into the red. Walk speed is 1.55 m/s, from `x = 46.5` to `x = 33.5`, which crosses both lanes. `on_road` is true while `x` is between 36.2 and 44.3.

If the light leaves red while they are still walking, they finish the crossing. They do not stop in the lane. The next red, they walk back the other way. If the signal button is off, they stay on the sidewalk even if the pedestrian button is on, because a crossing is tied to the red light. Turning the pedestrian button off sends them back to the sidewalk immediately and releases the cars.

While either person has `on_road` set, `apply_crossing` uses the same per-lane queue, aimed at `CROSS_S` (the arc length of that crosswalk). Cars in both lanes stop about 8 m before the people. A new overtake is refused inside 40 m of an occupied crossing, and an overtake already in progress is cancelled inside 32 m so the ego does not change lanes through them.

Manual driving with Space is not forced to stop for the light, the barrier, or the crossing. That matches the earlier signal behavior.

---

### 8.7 What Godot draws

`_build_signal` builds the light in the scene, independent of Python. Python only says which lamp is lit.

- A mast at about `(49.2, 4.5, 3.2)`, on the outer shoulder.
- A 14.5 m arm at height 8.7 m, reaching back over both lanes.
- Two heads under the arm, near `x = 42.2` and `x = 38.0`, `z = 3.2`, so they hang over the east straight just past the waiting point.
- Each head is a dark housing 1.35 m wide and 3.7 m tall.
- Three unshaded spheres of radius 0.48 m sit on the face toward negative Z, which is the direction the cars are coming from. Red is on top, then yellow, then green.
- Each lamp has an omni light, range 18 m, energy 0 until that color is active. Active energy is 10, so the lamp reads at night and not only as a tiny emissive pixel.
- A white stop bar, 11 m wide, sits at `(40.2, 0.08, −8)`. It is hidden until the button is on.

`_show_signal` paints only the lamp that matches `signal.state`. `"off"` leaves all three dark.

---

## 9. What Godot does, function by function

The script extends `Node3D` and states in its first comment that it renders telemetry and that the cars do not drive themselves.

### 9.1 Startup

`_ready` calls, in order:

1. `_init_xr` — if an OpenXR interface exists and initializes, the viewport uses XR and v-sync is turned off. Otherwise `use_xr` is false and `DesktopCamera` is current.
2. `_cache_world` — keeps the sun, the world environment, and the procedural sky material so night mode can edit them.
3. `_build_scenery` — lake, buildings, exit, clouds, birds, signal, barrier, and the two people.
4. `_build_hud` — wait text, status label, signal, obstacle, and pedestrian buttons, lane-camera inset.
5. `_build_path_viz` — the cyan unshaded path material.
6. `_setup_audio` — three procedural tone players.
7. Bind UDP on `127.0.0.1:4243`.

### 9.2 Every frame

`_process`:

1. Drift clouds.
2. Fly birds.
3. Resend the signal flag if 0.5 s has passed.
4. Fill engine, tick, and chime buffers.
5. Drain every UDP packet and apply the newest ones.
6. If autopilot is disengaged, send the keyboard.
7. If no packet has arrived for 1.2 s, show the waiting label and skip the rest.
8. Update the wheel and HUD, the camera, the blinkers, and the recorder.

### 9.3 Placing a car

`_ensure_vehicle` creates a node the first time an id is seen.

- It loads `res://cars/<model>.glb`. If that file is missing it tries `sedan.glb`. If both are missing it builds a colored box of size `(1.8, 1.2, 4.4)`.
- The mesh is yawed by `MODEL_YAW = 180` degrees. The Kenney models face the opposite way from Godot’s look-at forward. Without this yaw the cars drive backward visually.
- That 180 degree yaw also mirrors left and right. The blinker spheres are placed to match the picture, not the mesh’s original local axes: the lamp the driver reads as left is at local `x = +0.72`, and the right lamp is at local `x = −0.72`, both at `y = 0.55`, `z = −1.7`. Headlights sit at `z = −1.7` as well, which is the nose after the yaw.
- Body meshes are repainted with a solid color because the imported materials often come in white. Wheels are skipped so they stay dark. Ego is off-white. The nine NPCs have fixed colors: red, yellow, dark blue, near-black, light gray, green, purple, orange, and slate.
- For the ego only, the desktop camera is reparented to the car at local `(0, 3.6, 10.5)` with a −16 degree pitch. Because the car’s forward is negative Z, positive local Z is behind the car. That is the chase view. The XR origin is reparented to `(0.34, 1.18, −0.05)`, a seated head position. Lamps are attached. The cockpit is built and then hidden.

`_pose` sets global position from `pos` and calls `look_at` on `look` if the two points are more than 0.2 m apart.

### 9.4 The cockpit

`_attach_cockpit` builds a dark dash, a center `Label3D` that shows mode and speed, and a torus steering wheel with three spokes. The cockpit camera sits at `(0.34, 1.22, 0.22)` with a 62 degree field of view. The cabin node starts invisible.

C toggles `cockpit_view`. In that view the cockpit camera becomes current, the cabin is shown, and the exterior mesh is hidden so the camera is not inside the bodywork. The chase camera is the opposite. Right mouse button captures the mouse. Moving it adds yaw and pitch, clamped so the look cannot flip under the car. Releasing the button shows the cursor again, which is also how the signal button can be clicked.

### 9.5 Scenery

**Lake.** Two stadium polygons are built with `SurfaceTool`, using the same two-semicircle construction as the road. A sand ring uses radius 35.4 m and half-straight 22.5 m. The water uses radius 33.8 m, is slightly transparent, and is stored so night mode can brighten its emission. The road centerline radius is 40.15 m, so this water sits inside the asphalt and fills the infield.

**Buildings.** All boxes, with glass bands every 4 m of height. Numbers start at 101 and increase by 2, drawn as `Label3D` on the face that points toward the oval.

- Nine blocks on the west wall at `x = −60`, from `z = −56` to `z = 56`, with no gap. The west side of the oval is meant to show buildings and nothing else.
- A second row at `x = −78`.
- East blocks at `x = 60` and `x = 78`, but any block whose Z is within 16 m of zero is skipped. That gap is the exit.
- Rows across the north at `z = 80` and `z = 94`, and across the south at `z = −80` and `z = −94`.

Heights vary between 12 m and 30 m. Colors are a small set of concrete grays and a warm brown.

**Exit road.** A dark strip 78 m long and 8 m wide centered near `x = 92`, `z = 0`, with three yellow dashes, and a yellow `EXIT` label at `(78, 4.2, 5.5)` turned to face the oval.

**Clouds.** Seven groups of three white unshaded spheres. Each cloud stores a speed from 1.6 upward. Every frame they move in +X and wrap from `x = 140` back to `x = −140`.

**Birds.** Eight simple birds, each a sphere body and two thin wing boxes. They circle a stored center, bob in height, face a point slightly ahead on the circle, and flap with `sin(phase * 16)`.

### 9.6 HUD

Top left, in a cyan label:

- `AUTOPILOT ENGAGED` or `AUTOPILOT DISENGAGED`
- mode name with underscores turned into spaces (`LANE KEEP`, `OVERTAKE`, `MERGE RIGHT`, `MANUAL`)
- integer km/h
- the hint `N night   R record lap   C seat`
- a recording note when a lap capture is running or has finished

The signal button sits under that text. Bottom right is a 164×92 area labeled `LANE CAMERA`.

The center screen inside the cockpit repeats mode and km/h, and the wheel’s Z rotation is set to `steer_deg`.

### 9.7 Night, sound, and the lane inset

**N** calls `_set_night`.

- Sun energy drops from 1.35 to 0.16 and its color cools.
- Ambient energy drops from 0.55 to 0.08.
- Sky top, horizon, and ground colors switch between the daytime blue in `main.tscn` and a dark blue night.
- Every window band enables a warm emission.
- The lake emission increases.
- The two spot headlights become visible. They are energy 6, range 36 m, angle 24 degrees. They are visual only.

**Sound** is synthesized. There are no audio files. Each player is an `AudioStreamGenerator` at 22,050 Hz.

- Engine: a sine wave whose frequency is `48 + speed_kph * 1.15`. Faster driving raises the pitch. Volume is −10 dB.
- Indicator tick: when a blinker turns on, 900 samples of decaying noise are queued. The blink itself is on for 0.22 s of every 0.50 s.
- Mode chime: entering `OVERTAKE` or `MERGE_RIGHT` plays 7,700 samples, 660 Hz then 880 Hz, with a falling envelope. Volume is −8 dB.

**Lane camera.** Five times a second Python calls `generate_test_frame`. Curvature is the steering angle times 0.25, clamped to ±40. Lateral offset is `(right_lane − current_lane) * 22`, so a move into the left lane shifts the painted lines. The image is 480×360, resized to 160×90, JPEG quality 55, then base64. Godot decodes it with `Image.load_jpg_from_buffer` and puts it on the `TextureRect`.

The picture is not a render of the Godot camera. It is a drawing: sky, grass, a gray trapezoid, two white edge lines, and a dashed yellow center. `obstacle` is always false in the live call. The point of the inset is to show an OpenCV-style front view reacting to steering and lane offset.

If `opencv_perception_demo.py` is run by itself, `VisualLaneTracker` also runs. It warps the synthetic frame with `getPerspectiveTransform`, thresholds white and yellow in HSV, finds histogram peaks in the left and right halves, and prints a pixel error. That class is not called by `simulation_server.py`. The live demo generates the image. It does not close the loop by steering from the image. Steering comes from the track geometry and the lane state machine.

### 9.8 Recording one lap

**R** starts a capture. It cannot be toggled off early. The script creates `demo_frames` under the project, then at 15 frames per second saves the viewport with `get_viewport().get_texture().get_image().save_png`. Distance is the sum of chase-camera positions. At `LAP_METERS` (342) and at least 10 frames, it calls FFmpeg:

```text
ffmpeg -y -framerate 15 -start_number 0 -i demo_frames/frame_%04d.png -c:v libx264 -pix_fmt yuv420p demo_lap.mp4
```

Exit code 0 deletes the PNGs and the HUD says `Saved demo_lap.mp4`. Any other result leaves the frames in `demo_frames` and the HUD says so. FFmpeg has to be installed separately. Godot does not include it.

### 9.9 Scene file and project settings

`main.tscn` is the world the script is parented to.

- `VehicleRoot` carries the script. The script must not move this node. The track is its child, and moving the root would move the road.
- `WorldEnvironment` uses a procedural sky: top `(0.35, 0.55, 0.85)`, horizon `(0.75, 0.82, 0.9)`, ground bottom `(0.15, 0.18, 0.14)`, ground horizon `(0.45, 0.5, 0.42)`. Background mode is sky. Ambient light comes from the sky at energy 0.55. Tonemap mode is 2.
- `DirectionalLight3D` is tilted, energy 1.35, shadows on. Its position is `(0, 40, 0)`. Directional lights use rotation, so the position is only a marker.
- `track_environment` is an instance of the GLB.
- `DesktopCamera` starts at `(45, 4, 25)`, FOV 70, and is marked current. As soon as the ego exists, the script reparents this camera onto the car. The starting transform only matters for the first frames before a packet arrives.
- `XROrigin3D`, `XRCamera3D` at height 1.4, and left and right controllers named `left_hand` and `right_hand`.

`project.godot`:

- Name `Autonomous_Vehicle`, features `4.7` and `Forward Plus`.
- Main scene uid points at `main.tscn`.
- Window stretch mode `canvas_items`, aspect `expand`, so the HUD scales with the window.
- VSync mode 0 (disabled) at the project level as well.
- 3D physics engine Jolt. Unused by the kinematic cars.
- Windows rendering driver `d3d12`.
- `openxr/enabled=true`.

---

## 10. Controls

| Input | Effect |
| --- | --- |
| Enable signal | Toggles the light. Off restores the original drive. On starts on green. |
| Enable obstacle | Places or removes the stopped barrier in the right lane. |
| Enable pedestrians | Shows two people at the exit. They cross only while the signal is red. |
| C | Chase camera or hidden cockpit. |
| Space | Engage or disengage autopilot. |
| W / Up | Throttle while disengaged. |
| A / Left, D / Right | Steer across the lanes while disengaged. |
| N | Day or night. |
| R | Record one lap to `demo_lap.mp4` if FFmpeg exists. |
| Right mouse | Look around. Release it to click the button. |

---

## 11. Design decisions that matter in a report

**Split brain and renderer.** The driving rules can be printed, logged, and restarted without reloading meshes. Godot can be closed and reopened while Python keeps the cars moving. The cost is that both programs must be running, and a stale Python process will keep the old behavior until it is restarted.

**Kinematic oval instead of a physics vehicle.** A full vehicle needs suspension, tire friction, and a collision world. Those were the original PyBullet goal. On this machine the pip build could not find the Windows SDK. Even after a conda binary exists, a physics car on a closed oval is harder to keep in lane and harder to make overtake cleanly. The demo therefore treats the road as a measured centerline and treats lane offset as a number. The picture still looks like driving because position, heading, wheel angle, and indicators all come from that motion.

**Arc length, not angle.** The oval is not a circle. Any controller that only increments an angle will skip the straights. Section 6.3 is the fix, and it is also why the signal can be placed “9 meters before the exit” in real meters.

**Godot does not simulate traffic.** If the packet stops, cars freeze and the waiting label returns. They do not have a second, hidden controller.

**The signal, the barrier, and the crossing are opt-in.** Each has its own button and each defaults to off, so a demonstration of ordinary overtaking is unchanged until the operator asks for that feature. Pedestrians are also tied to the red lamp: the pedestrian button only lets them wait on the sidewalk until **Enable signal** is on and the light is red.

**Indicators were placed after the model yaw.** A 180 degree mesh yaw swaps visual left and right. The lamp coordinates are swapped to match the side the viewer sees. The blinker string from Python is still `"left"` when the car is moving to the negative-lane side.

**The lane inset is illustrative.** It shows the OpenCV image pipeline and it moves with the car, but it is not a sensor looking at `track_environment.glb`. A report should not describe it as camera-based lane detection of the 3D scene. The detection class is in the same file and can be described as a standalone test of inverse perspective mapping and color thresholding.

**The Blender script and the runtime oval are related, not identical.** The script’s radius is 45 m and its straight is 50 m. The controller was fitted to the imported mesh at radius 40.15 m and straight 45 m. Regenerating the GLB from the script without also refitting `TRACK_RADIUS` and `TRACK_STRAIGHT` would put the cars beside the visible asphalt.

**Car paint is procedural.** The GLBs supply the shape. Godot replaces materials so the ten cars can be told apart. Credits for the meshes belong to the Kenney vehicle kit, which is CC0.

---

## 12. What was tried and then changed

These are part of the project history and explain why the code looks the way it does.

- **PyBullet as the simulator.** Planned as the physics world. The Windows pip install compiled from source and stopped on a missing `string.h`. The shipped server does not import PyBullet.
- **Box cars and a cabin as the default view.** The first Godot cars were boxes, and a cabin was the main camera. The default is now a chase camera behind Kenney meshes. The cabin remains, hidden until C.
- **Angle-based motion.** Cars disappeared at the end of each straight and showed up a straight’s length ahead. Replaced by `track_frame`.
- **An overtake that never finished.** The ego matched speed with a car in the left lane and stayed beside it. Braking was limited to a real overlap under 6 m, and an overtake now gives up after 5 seconds if the left lane is blocked and the original target is still far ahead.
- **Reversed indicators.** Left and right lamps were swapped after `MODEL_YAW` was taken into account.
- **Lake and buildings swapped relative to an early request.** The lake is inside the oval. Buildings are outside. The west side is a solid row. The east side has a gap and an exit road.
- **A signal that stopped every car on the same point.** Cars overlapped at the line. The queue rule and the “do not change lanes into the queue” rule replaced that. The lamp was also too small and faced away from traffic. It is now a gantry over the lanes, facing the cars that approach on the east straight.
- **A Godot parse error on `sky_mat`.** The sky material variable has to be declared on the script. Night mode assigns it in `_cache_world` and reads it in `_set_night`.

---

## 13. Limits of the demo

State these plainly if the report has a limitations section.

- Cars do not have mass, brakes, or tire grip. Speed changes are linear interpolations.
- NPCs stay in their own lane for ordinary traffic. The one exception is the barrier: a right-lane NPC moves left to pass it when that lane is free, then returns. They do not overtake a moving car.
- There is no real collision mesh between cars. A gap rule keeps them apart. If two cars were spawned on top of each other they would not physically push apart.
- The signal, the barrier, and the crossing do not stop a car that is being driven manually with Space.
- The OpenCV view is synthetic. It does not steer the car.
- The Blender generator’s numeric size is not the numeric size of the controller.
- OpenXR is enabled, but the polished demo path is the desktop chase camera. Controller buttons are not what drive the car.
- Recording depends on FFmpeg being installed.
- The server and the game are two processes. After any edit to `simulation_server.py` the Python window must be restarted. After any edit to the GDScript, Play must be started again.
- There is no map beyond one oval. The exit road is visual. Pedestrians cross the oval at that exit. They do not use a sidewalk network anywhere else.

---

## 14. One-page map of “which code runs”

| What you see | Code that decides it | Code that draws it |
| --- | --- | --- |
| Car position and heading | `track_pose`, `integrate` | `_pose`, Kenney GLB, `MODEL_YAW` |
| Ego staying in lane and passing | `step_ego` | blinkers, cyan path, HUD mode text |
| Other cars slowing for the car ahead | `step_npcs`, `closest_ahead` | same vehicle nodes |
| Wheel turning | `integrate` curvature plus lane rate | `_update_wheel_and_hud` |
| Signal lamps and stop line | `step_signal`, `apply_signal` | `_build_signal`, `_show_signal` |
| Signal, obstacle, and pedestrian buttons | `poll_godot` | `_toggle_signal`, `_toggle_obstacle`, `_toggle_pedestrians` |
| Barrier in the right lane, and cars going around it | `apply_obstacle`, `_update_obstacle_pass`, `_obstacle_lane_target` | `_build_obstacle`, `_show_obstacle` |
| People at the exit | `step_pedestrians`, `apply_crossing` | `_build_pedestrians`, `_show_pedestrians` |
| Lake, buildings, exit, clouds, birds | nothing in Python | `_build_scenery` and the per-frame cloud and bird updates |
| Road mesh | not used as a collider | `track_environment.glb` from Blender |
| Lane-camera inset | `generate_test_frame`, JPEG, base64 | `_show_lane_frame` |
| Night | nothing in Python | `_set_night` |
| Engine and chimes | speed and mode in the packet | `_fill_audio` |
| Lap video | distance traveled in Godot | `_update_recording`, FFmpeg |
| VR headset | nothing in Python | `_init_xr`, `XROrigin3D` |

The shortest accurate description of the project is: Blender made the road, Godot draws a society oval and the vehicles, and a Python kinematic autopilot on a measured centerline tells Godot where those vehicles are, when they may pass, when an optional traffic light should hold them, when a barrier should make them brake and go around, and when two pedestrians on a red light should hold them at the exit.

---

## 15. Original brief against what was built

“Built” means it is in the running demo. “Partial” means a related behavior exists. “Not built” means it is future work.

| Brief item | Status | What the demo actually does |
| --- | --- | --- |
| A virtual car navigates a simulated road | Built | The ego sedan drives a closed oval with nine other vehicles. Godot renders. Python decides motion. |
| Lane detection | Partial | The car stays in lane because the centerline is known. A synthetic OpenCV road image is shown in the corner and shifts with the lane. `VisualLaneTracker` can measure lane deviation on that synthetic image, but the live autopilot does not steer from it. |
| Traffic signals | Built | Opt-in button. Green 12 s, yellow 3 s, red 9 s. Cars queue per lane at the east exit. Off leaves the original autopilot unchanged. |
| Pedestrians | Built | Opt-in button. Two people wait at the exit and cross only while the signal is red. Cars in both lanes brake until the road is clear. If the signal button is off, they stay on the sidewalk. |
| Obstacles | Built | Opt-in button. A stopped orange-and-white barrier sits in the right lane on the west straight. Cars brake and queue. The ego overtakes when the left lane is free. Other right-lane cars pass one at a time and return to their lane. The barrier is not removed to make them move. |
| Autonomous braking | Built | Speed is reduced for a slower lead, for a red or yellow light, for the barrier, and for a pedestrian on the road. This is a kinematic gap rule, not a brake-pedal or tire model. |
| Path planning | Partial | The route is the measured oval. The planner chooses the right lane or a temporary move into the left lane to pass a slower car or the barrier, then merges back. A cyan preview shows that path. It does not search a new route off the oval. |
| PyBullet | Not built | It was the planned physics world. The Windows pip build failed, and the running server does not import it. Motion is kinematic on the measured centerline. |
| OpenCV and NumPy | Built, with a limit | Both are in the project. OpenCV draws the lane inset. NumPy supports that script. The image is not a camera view of the 3D road. |
| VR | Partial | OpenXR is enabled. The finished view is the desktop chase camera. A cockpit is available with the C key. |

The lane inset does not steer the car. PyBullet is not in the running server. The route does not leave the oval.
