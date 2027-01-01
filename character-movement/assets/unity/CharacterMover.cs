using System;
using UnityEngine;

/// Body movement. Set WishDirection every frame and call PressJump / ReleaseJump from input or AI code.
[RequireComponent(typeof(CharacterController)), DefaultExecutionOrder(-100)]
public class CharacterMover : MonoBehaviour
{
    public float maxSpeed = 5.5f, timeToSpeed = 0.15f, timeToStop = 0.1f, airControl = 0.4f, turnRate = 14f;
    [Header("Jump")]
    public float jumpHeight = 1.2f;
    public float timeToApex = 0.35f, hangSpeed = 1f, hangScale = 0.5f, fallScale = 1.8f, cutScale = 2.5f, maxFallSpeed = 30f;
    public float coyoteTime = 0.1f, bufferTime = 0.1f, snapDistance = 0.3f;
    public LayerMask groundMask = ~0;

    public Vector3 WishDirection { get; set; } // world space, flat, length 0 to 1
    public Vector3 Velocity { get; private set; }
    public bool Grounded { get; private set; }
    public bool Warping { get; private set; }
    public event Action Jumped;
    public event Action<float> Landed; // impact speed

    CharacterController body;
    Vector3 flat, groundNormal = Vector3.up;
    float vertical, coyote, buffer;
    bool held;

    Vector3 warpTarget, warpTravel;
    Quaternion warpRotation;
    AnimationCurve warpForward, warpUp;
    float warpTime, warpDuration;

    void Awake()
    {
        body = GetComponent<CharacterController>();
        ProbeGround();
    }

    public void PressJump() { held = true; buffer = bufferTime; }
    public void ReleaseJump() { held = false; }

    /// Setting transform.position directly is ignored while the CharacterController is enabled.
    public void Teleport(Vector3 position)
    {
        body.enabled = false;
        transform.position = position;
        body.enabled = true;
        flat = Velocity = Vector3.zero;
        vertical = 0;
        ProbeGround();
    }

    void Update()
    {
        float dt = Time.deltaTime;
        if (dt <= 0) return;
        if (Warping) { StepWarp(dt); return; }

        coyote = Grounded ? coyoteTime : coyote - dt;
        buffer -= dt;

        Vector3 goal = Vector3.ClampMagnitude(WishDirection, 1) * maxSpeed;
        bool braking = goal.sqrMagnitude < 1e-4f || Vector3.Dot(flat, goal) < 0;
        float rate = maxSpeed / (braking ? timeToStop : timeToSpeed) * (Grounded ? 1 : airControl);
        flat = Vector3.MoveTowards(flat, goal, rate * dt);

        float g = 2 * jumpHeight / (timeToApex * timeToApex);
        bool wasGrounded = Grounded;
        if (buffer > 0 && coyote > 0)
        {
            vertical = Mathf.Sqrt(2 * g * jumpHeight - hangSpeed * hangSpeed * (1 / hangScale - 1));
            buffer = coyote = 0;
            Grounded = false;
            wasGrounded = false;
            Jumped?.Invoke();
        }

        Vector3 move;
        float impact = 0;
        if (Grounded)
        {
            vertical = 0;
            move = AlongSurface(flat, groundNormal) * dt;
        }
        else
        {
            float fall = Gravity(g);
            move = flat * dt + Vector3.up * (vertical * dt - 0.5f * fall * dt * dt); // exact, so height is the same at any fps
            vertical = Mathf.Max(vertical - fall * dt, -maxFallSpeed);
            impact = -vertical;
        }

        Vector3 before = transform.position;
        CollisionFlags hit = body.Move(move);
        if ((hit & CollisionFlags.Above) != 0 && vertical > 0) vertical = 0;
        if (vertical <= 0) ProbeGround(); else Grounded = false; // never snap while rising

        if (Grounded && !wasGrounded) { vertical = 0; Landed?.Invoke(impact); }
        Velocity = Grounded ? (transform.position - before) / dt : flat + Vector3.up * vertical;

        if (WishDirection.sqrMagnitude > 1e-4f)
            transform.rotation = Quaternion.Slerp(transform.rotation, Quaternion.LookRotation(WishDirection, Vector3.up), 1 - Mathf.Exp(-turnRate * dt));
    }

    float Gravity(float g)
    {
        if (vertical > hangSpeed && !held) return g * cutScale;
        if (Mathf.Abs(vertical) <= hangSpeed) return g * hangScale;
        return vertical < 0 ? g * fallScale : g;
    }

    static Vector3 AlongSurface(Vector3 velocity, Vector3 normal)
    {
        Vector3 along = Vector3.ProjectOnPlane(velocity, normal);
        return along.sqrMagnitude > 1e-8f ? along.normalized * velocity.magnitude : along;
    }

    // CharacterController.isGrounded flickers on slopes, so probe instead and snap down over crests.
    void ProbeGround()
    {
        float radius = body.radius * 0.95f;
        Vector3 from = transform.TransformPoint(body.center) + Vector3.down * (body.height * 0.5f - body.radius);
        float reach = (body.radius - radius) + body.skinWidth + (Grounded ? snapDistance : 0.02f);
        bool found = Physics.SphereCast(from, radius, Vector3.down, out RaycastHit hit, reach, groundMask, QueryTriggerInteraction.Ignore);
        bool walkable = found && Vector3.Angle(hit.normal, Vector3.up) <= body.slopeLimit;
        if (Grounded && walkable) body.Move(Vector3.down * Mathf.Max(0, hit.distance - (body.radius - radius) - body.skinWidth));
        Grounded = walkable;
        groundNormal = walkable ? hit.normal : Vector3.up;
    }

    /// Motion warping. clipTravel is the clip's root movement in local space (x unused, y up, z forward);
    /// the curves run 0 to 1 and give its progress. Play the clip only when this returns true.
    public bool StartWarp(Vector3 clipTravel, AnimationCurve forward, AnimationCurve up, float duration, Vector3 target, Quaternion rotation, float maxStretch = 0.3f)
    {
        Vector3 travel = transform.rotation * clipTravel;
        if ((target - transform.position - travel).magnitude > travel.magnitude * maxStretch) return false;
        Vector3 low = target + Vector3.up * (body.radius + 0.05f), high = target + Vector3.up * (body.height - body.radius + 0.05f);
        if (Physics.CheckCapsule(low, high, body.radius * 0.95f, groundMask, QueryTriggerInteraction.Ignore)) return false;
        warpTarget = target; warpRotation = rotation; warpTravel = travel;
        warpForward = forward; warpUp = up; warpTime = 0; warpDuration = duration;
        body.enabled = false; // the vaulted obstacle would block it
        Warping = true;
        return true;
    }

    public void CancelWarp()
    {
        Warping = false;
        body.enabled = true;
        flat = new Vector3(Velocity.x, 0, Velocity.z);
        vertical = Velocity.y;
        Grounded = false;
    }

    Vector3 WarpRoot(float t)
    {
        t = Mathf.Clamp01(t / warpDuration);
        return new Vector3(warpTravel.x, 0, warpTravel.z) * warpForward.Evaluate(t) + Vector3.up * (warpTravel.y * warpUp.Evaluate(t));
    }

    void StepWarp(float dt)
    {
        float left = warpDuration - warpTime, step = Mathf.Min(dt, left), part = step / Mathf.Max(left, 1e-6f);
        Vector3 now = WarpRoot(warpTime);
        Vector3 error = warpTarget - transform.position - (WarpRoot(warpDuration) - now);
        Vector3 move = WarpRoot(warpTime + step) - now + error * part;
        transform.position += move;
        transform.rotation = Quaternion.Slerp(transform.rotation, warpRotation, part);
        Velocity = move / Mathf.Max(step, 1e-6f);
        warpTime += step;
        if (left <= dt) CancelWarp(); // leaves with its own momentum
    }
}
