extends SceneTree

var failures: int = 0
var shape: RID


func _initialize() -> void:
	call_deferred(&"_run")


func _run() -> void:
	_check(ClassDB.class_exists(&"Box3DPhysicsServer3D"), "Box3D extension is loaded")
	if failures > 0:
		quit(1)
		return
	shape = PhysicsServer3D.box_shape_create()
	PhysicsServer3D.shape_set_data(shape, Vector3(0.5, 0.5, 0.5))
	for free_axis: int in 3:
		await _teleport_case(free_axis)
	await _recycled_world_case()
	PhysicsServer3D.free_rid(shape)
	print("RESULT: ", "PASS" if failures == 0 else "FAIL", " - motion locks preserve teleports and body/world lifetime")
	quit(0 if failures == 0 else 1)


func _space() -> RID:
	var space: RID = PhysicsServer3D.space_create()
	PhysicsServer3D.area_set_param(space, PhysicsServer3D.AREA_PARAM_GRAVITY, 0.0)
	PhysicsServer3D.space_set_active(space, true)
	return space


func _body(space: RID, free_axis: int, position: Vector3 = Vector3.ZERO) -> RID:
	var body: RID = PhysicsServer3D.body_create()
	PhysicsServer3D.body_set_mode(body, PhysicsServer3D.BODY_MODE_RIGID)
	PhysicsServer3D.body_set_param(body, PhysicsServer3D.BODY_PARAM_GRAVITY_SCALE, 0.0)
	PhysicsServer3D.body_set_enable_continuous_collision_detection(body, false)
	PhysicsServer3D.body_set_collision_layer(body, 0)
	PhysicsServer3D.body_set_state(body, PhysicsServer3D.BODY_STATE_TRANSFORM, Transform3D(Basis.IDENTITY, position))
	PhysicsServer3D.body_add_shape(body, shape)
	PhysicsServer3D.body_set_axis_lock(body, PhysicsServer3D.BODY_AXIS_LINEAR_X, true)
	for axis: int in 3:
		if axis != free_axis:
			PhysicsServer3D.body_set_axis_lock(body, PhysicsServer3D.BODY_AXIS_ANGULAR_X << axis, true)
	PhysicsServer3D.body_set_space(body, space)
	return body


func _teleport_case(free_axis: int) -> void:
	var space: RID = _space()
	var body: RID = _body(space, free_axis)
	for frame: int in 3:
		await physics_frame
	var pose := Transform3D(Basis.from_euler(Vector3(0.35, -0.2, 0.15)), Vector3(12, 4, -3))
	PhysicsServer3D.body_set_state(body, PhysicsServer3D.BODY_STATE_TRANSFORM, pose)
	PhysicsServer3D.body_set_state(body, PhysicsServer3D.BODY_STATE_LINEAR_VELOCITY, Vector3.ZERO)
	PhysicsServer3D.body_set_state(body, PhysicsServer3D.BODY_STATE_ANGULAR_VELOCITY, Vector3.ZERO)
	for frame: int in 30:
		await physics_frame
	var actual: Transform3D = PhysicsServer3D.body_get_state(body, PhysicsServer3D.BODY_STATE_TRANSFORM)
	_check(actual.origin.distance_to(pose.origin) < 0.02, "explicit translation rebases the linear anchor, free angular axis %d" % free_axis)
	_check(actual.basis.get_rotation_quaternion().angle_to(pose.basis.get_rotation_quaternion()) < 0.01, "explicit rotation rebases the angular frame, free axis %d" % free_axis)
	PhysicsServer3D.body_apply_central_impulse(body, Vector3(8, 3, 0))
	PhysicsServer3D.body_apply_torque_impulse(body, Vector3.ONE * 0.1)
	for frame: int in 20:
		await physics_frame
	actual = PhysicsServer3D.body_get_state(body, PhysicsServer3D.BODY_STATE_TRANSFORM)
	var linear: Vector3 = PhysicsServer3D.body_get_state(body, PhysicsServer3D.BODY_STATE_LINEAR_VELOCITY)
	var angular: Vector3 = PhysicsServer3D.body_get_state(body, PhysicsServer3D.BODY_STATE_ANGULAR_VELOCITY)
	_check(abs(actual.origin.x - pose.origin.x) < 0.02 and abs(linear.x) < 0.01 and actual.origin.y > pose.origin.y + 0.2, "teleported linear lock holds X while Y remains free, angular axis %d" % free_axis)
	var locked_angular: Vector3 = angular
	locked_angular[free_axis] = 0.0
	_check(locked_angular.length() < 0.02 and abs(angular[free_axis]) > 0.05, "two angular locks preserve only the selected free world axis %d" % free_axis)
	PhysicsServer3D.free_rid(body)
	PhysicsServer3D.free_rid(space)


func _recycled_world_case() -> void:
	var old_space: RID = _space()
	var detached: RID = _body(old_space, 0)
	# Body removal destroys both private motion-lock joints. Freeing/recreating
	# the world lets their old numeric IDs alias the next body's live joints.
	PhysicsServer3D.body_set_space(detached, RID())
	PhysicsServer3D.free_rid(old_space)
	var new_space: RID = _space()
	var survivor: RID = _body(new_space, 0, Vector3(25, 0, 0))
	PhysicsServer3D.body_set_space(detached, new_space)
	PhysicsServer3D.body_apply_central_impulse(survivor, Vector3(8, 0, 0))
	PhysicsServer3D.body_apply_torque_impulse(survivor, Vector3(0, 0.1, 0.1))
	for frame: int in 30:
		await physics_frame
	var pose: Transform3D = PhysicsServer3D.body_get_state(survivor, PhysicsServer3D.BODY_STATE_TRANSFORM)
	var angular: Vector3 = PhysicsServer3D.body_get_state(survivor, PhysicsServer3D.BODY_STATE_ANGULAR_VELOCITY)
	_check(abs(pose.origin.x - 25.0) < 0.02, "reattaching a body cannot destroy another body's linear lock in a reused world slot")
	_check(abs(angular.y) < 0.02 and abs(angular.z) < 0.02, "reattaching a body cannot destroy another body's angular lock in a reused world slot")
	# Also repeat detach/attach within a live world and ensure its own new locks hold.
	PhysicsServer3D.body_set_space(detached, RID())
	PhysicsServer3D.body_set_space(detached, new_space)
	PhysicsServer3D.body_apply_central_impulse(detached, Vector3(8, 0, 0))
	for frame: int in 20:
		await physics_frame
	pose = PhysicsServer3D.body_get_state(detached, PhysicsServer3D.BODY_STATE_TRANSFORM)
	_check(abs(pose.origin.x) < 0.02, "repeated body detachment recreates its own linear lock")
	PhysicsServer3D.free_rid(detached)
	PhysicsServer3D.free_rid(survivor)
	PhysicsServer3D.free_rid(new_space)


func _check(condition: bool, message: String) -> void:
	if condition:
		print("PASS: ", message)
	else:
		failures += 1
		push_error("FAIL: " + message)
