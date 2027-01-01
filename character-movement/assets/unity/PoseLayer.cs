using System;
using UnityEngine;

/// Procedural pose on top of the Animator. Put it on the Animator's object, whose Update Mode must be Normal.
/// Every bone listed here must be keyed by the clips, otherwise its rotation adds up frame after frame.
[RequireComponent(typeof(Animator))]
public class PoseLayer : MonoBehaviour
{
    [Serializable]
    public class Limb
    {
        public Transform upper, lower, end;
        [Range(0, 1)] public float touchDown; // phase at which this foot lands
        [NonSerialized] public Vector3 offset, anchor, normal = Vector3.up, position;
        [NonSerialized] public Quaternion rotation;
        [NonSerialized] public float height;
        [NonSerialized] public bool locked, wasContact;
    }

    public CharacterMover mover;
    public LayerMask groundMask = ~0;
    public string phaseParameter = "Phase"; // drives Motion Time on the locomotion state
    [Header("Gait")]
    public float clipSpeed = 4f; // m/s at which the clip does not slide
    public float clipStride = 2.6f; // metres per full cycle
    [Range(0, 1)] public float contactPart = 0.4f; // about 0.6 walking, 0.35 running
    [Header("Body")]
    public float maxLean = 14f;
    public float pelvisYaw = 8f, maxDip = 0.3f, takeoffDip = 0.08f;
    [Header("Bones")]
    public Transform hips;
    public Transform head;
    public Transform[] spine;
    public Limb leftLeg = new Limb(), rightLeg = new Limb { touchDown = 0.5f };
    [Header("Hand IK")]
    public Limb hand = new Limb();
    public Transform handTarget; // child of the held or touched object

    const float Spring = 12f;
    Animator animator;
    Limb[] legs;
    Vector3 lean, leanVelocity, lastVelocity, lastPosition;
    float phase, stride = 1, dip, dipVelocity, drop, handWeight;
    int phaseId;

    void Awake()
    {
        animator = GetComponent<Animator>();
        phaseId = Animator.StringToHash(phaseParameter);
        legs = new[] { leftLeg, rightLeg };
        bool ready = mover && hips && head && spine.Length > 0;
        foreach (Limb leg in legs) ready &= leg.upper && leg.lower && leg.end;
        if (!ready) { Debug.LogWarning("PoseLayer: bones are not assigned, layer disabled", this); enabled = false; return; }
        mover.Jumped += OnJumped;
        mover.Landed += OnLanded;
        ResetPose();
    }

    void OnDestroy()
    {
        if (!mover) return;
        mover.Jumped -= OnJumped;
        mover.Landed -= OnLanded;
    }

    void OnJumped() => Kick(takeoffDip);
    void OnLanded(float speed) => Kick(Mathf.Clamp01((speed - 2) / 10) * maxDip);

    /// Anticipation and landing recovery: dip the pelvis by `amount` metres, then recover.
    public void Kick(float amount) => dipVelocity = -amount * Spring * Mathf.Exp(1);

    /// Call after a teleport, respawn or long time off screen.
    public void ResetPose()
    {
        dip = dipVelocity = drop = handWeight = 0;
        lean = leanVelocity = Vector3.zero;
        lastVelocity = mover.Velocity;
        lastPosition = mover.transform.position;
        foreach (Limb leg in legs)
        {
            leg.offset = Vector3.zero; leg.normal = Vector3.up; leg.height = 0;
            leg.locked = leg.wasContact = false;
        }
    }

    void Update() // before the Animator samples
    {
        float speed = Flat(mover.Velocity).magnitude;
        stride = Mathf.Lerp(1, Mathf.Clamp(speed / clipSpeed, 0.75f, 1.25f), speed);
        if (mover.Grounded) phase = Mathf.Repeat(phase + speed * Time.deltaTime / (clipStride * stride), 1);
        animator.SetFloat(phaseId, phase);
    }

    void LateUpdate() // after the Animator wrote the pose
    {
        float dt = Time.deltaTime;
        if (dt <= 0) return;
        Vector3 origin = mover.transform.position, velocity = Flat(mover.Velocity);
        float speed = velocity.magnitude;
        bool grounded = mover.Grounded && !mover.Warping;
        if (Vector3.Distance(origin, lastPosition) > 1 + mover.Velocity.magnitude * dt * 2) ResetPose();
        lastPosition = origin;

        // 1. Feet, read before the pelvis moves.
        Vector3 hipCentre = hips.position;
        foreach (Limb leg in legs)
        {
            Vector3 foot = leg.end.position;
            if (speed > 0.1f && grounded)
            {
                Vector3 forward = velocity / speed;
                foot += forward * (Vector3.Dot(foot - hipCentre, forward) * (stride - 1));
            }
            FindGround(leg, foot, origin, grounded, dt);
            foot.y += leg.height;
            bool contact = grounded && (speed < 0.1f || Mathf.Repeat(phase - leg.touchDown, 1) < contactPart);
            leg.position = Lock(leg, foot, contact, dt);
            leg.rotation = Quaternion.FromToRotation(Vector3.up, leg.normal) * leg.end.rotation;
        }

        // 2. Pelvis and spine.
        SpringTo(ref dip, ref dipVelocity, 0, Spring, dt);
        float reach = Mathf.Min(ReachDrop(legs[0]), ReachDrop(legs[1]));
        drop = Damp(drop, reach, 25, dt);
        Vector3 goal = Vector3.ClampMagnitude((velocity - lastVelocity) / dt / 9.8f * 0.5f, Mathf.Tan(maxLean * Mathf.Deg2Rad));
        lastVelocity = velocity;
        SpringTo(ref lean, ref leanVelocity, grounded ? goal : Vector3.zero, 10, dt);
        float angle = Mathf.Atan(lean.magnitude) * Mathf.Rad2Deg * 0.5f;
        Quaternion halfLean = Quaternion.AngleAxis(angle, Vector3.Cross(Vector3.up, lean)); // tilts up towards the acceleration
        float yaw = grounded ? pelvisYaw * Mathf.Clamp01(speed / mover.maxSpeed) * Mathf.Sin(2 * Mathf.PI * phase) : 0;

        hips.position = origin + halfLean * (hips.position - origin) + Vector3.up * (dip + drop);
        hips.rotation = halfLean * Quaternion.AngleAxis(yaw, Vector3.up) * hips.rotation;
        float share = 1f / spine.Length;
        foreach (Transform bone in spine)
            bone.rotation = Quaternion.Slerp(Quaternion.identity, halfLean, share) * Quaternion.AngleAxis(-2 * yaw * share, Vector3.up) * bone.rotation;
        head.rotation = Quaternion.AngleAxis(yaw, Vector3.up) * Quaternion.Inverse(halfLean) * head.rotation;

        // 3. Legs, then the hand, so both stay where they belong.
        foreach (Limb leg in legs) Solve(leg, leg.position, leg.rotation, 1, mover.transform.forward);
        if (hand.upper) SolveHand(dt);
    }

    void SolveHand(float dt)
    {
        bool reachable = false;
        if (handTarget)
        {
            float length = Vector3.Distance(hand.upper.position, hand.lower.position) + Vector3.Distance(hand.lower.position, hand.end.position);
            Vector3 to = handTarget.position - hand.upper.position;
            reachable = to.magnitude < length * 0.95f && Vector3.Dot(to, mover.transform.forward) > -0.1f;
            hand.position = handTarget.position;
            hand.rotation = handTarget.rotation;
        }
        handWeight = Mathf.MoveTowards(handWeight, reachable ? 1 : 0, dt / 0.15f);
        if (handWeight > 0) Solve(hand, hand.position, hand.rotation, handWeight, Vector3.down - mover.transform.forward);
    }

    void FindGround(Limb leg, Vector3 foot, Vector3 origin, bool grounded, float dt)
    {
        float height = 0;
        Vector3 normal = Vector3.up;
        if (grounded && Physics.Raycast(new Vector3(foot.x, origin.y + 0.5f, foot.z), Vector3.down, out RaycastHit hit, 1, groundMask, QueryTriggerInteraction.Ignore))
        {
            height = hit.point.y - origin.y;
            normal = Vector3.RotateTowards(Vector3.up, hit.normal, 30 * Mathf.Deg2Rad, 0);
        }
        leg.height = Damp(leg.height, height, 25, dt);
        leg.normal = Vector3.Slerp(leg.normal, normal, 1 - Mathf.Exp(-15 * dt));
    }

    static Vector3 Lock(Limb leg, Vector3 foot, bool contact, float dt)
    {
        if (contact && !leg.wasContact) { leg.locked = true; leg.anchor = foot + leg.offset; }
        if (leg.locked && (!contact || Vector3.Distance(leg.anchor, foot) > 0.25f)) leg.locked = false;
        leg.offset = leg.locked ? leg.anchor - foot : leg.offset * Mathf.Exp(-20 * dt);
        leg.wasContact = contact;
        return foot + leg.offset;
    }

    // How far the pelvis must sink so that a leg can reach its planted foot.
    float ReachDrop(Limb leg)
    {
        if (!leg.wasContact) return 0;
        Vector3 hip = leg.upper.position;
        float reach = (Vector3.Distance(hip, leg.lower.position) + Vector3.Distance(leg.lower.position, leg.end.position)) * 0.995f;
        float side = Flat(leg.position - hip).magnitude;
        return Mathf.Clamp(leg.position.y + Mathf.Sqrt(Mathf.Max(0, reach * reach - side * side)) - hip.y, -maxDip, 0);
    }

    static void Solve(Limb limb, Vector3 target, Quaternion rotation, float weight, Vector3 fallbackPole)
    {
        Vector3 a = limb.upper.position, b = limb.lower.position, c = limb.end.position;
        Quaternion animated = limb.end.rotation;
        target = Vector3.Lerp(c, target, weight);
        float upper = Vector3.Distance(a, b), lower = Vector3.Distance(b, c);
        Vector3 axis = (target - a).normalized;
        float length = Mathf.Clamp(Vector3.Distance(a, target), Mathf.Abs(upper - lower) + 1e-4f, (upper + lower) * 0.999f);
        Vector3 pole = b - (a + c) * 0.5f; // keep the bend the clip already has
        if (pole.magnitude < 0.01f) pole = fallbackPole;
        pole = Vector3.ProjectOnPlane(pole, axis).normalized;
        float along = (upper * upper - lower * lower + length * length) / (2 * length);
        Vector3 joint = a + axis * along + pole * Mathf.Sqrt(Mathf.Max(0, upper * upper - along * along));
        limb.upper.rotation = Quaternion.FromToRotation(b - a, joint - a) * limb.upper.rotation;
        limb.lower.rotation = Quaternion.FromToRotation(limb.end.position - limb.lower.position, a + axis * length - limb.lower.position) * limb.lower.rotation;
        limb.end.rotation = Quaternion.Slerp(animated, rotation, weight);
    }

    /// Kinetic chain: call from a LateUpdate that runs before this one. `curve` is 0 to 1 over the swing,
    /// bones run from hips to hand, and the hand peaks exactly where the curve does.
    public static void ApplyChain(Transform[] bones, Vector3 localAxis, float[] degrees, AnimationCurve curve, float t, float duration, float delay = 0.025f)
    {
        for (int i = 0; i < bones.Length; i++)
        {
            float time = Mathf.Clamp01((t + (bones.Length - 1 - i) * delay) / duration);
            bones[i].localRotation *= Quaternion.AngleAxis(degrees[i] * curve.Evaluate(time), localAxis);
        }
    }

    static Vector3 Flat(Vector3 v) => new Vector3(v.x, 0, v.z);
    static float Damp(float x, float target, float rate, float dt) => target + (x - target) * Mathf.Exp(-rate * dt);

    static void SpringTo(ref float x, ref float v, float target, float omega, float dt)
    {
        float d = x - target, j = (v + omega * d) * dt, k = Mathf.Exp(-omega * dt);
        x = target + (d + j) * k;
        v = (v - omega * j) * k;
    }

    static void SpringTo(ref Vector3 x, ref Vector3 v, Vector3 target, float omega, float dt)
    {
        Vector3 d = x - target, j = (v + omega * d) * dt;
        float k = Mathf.Exp(-omega * dt);
        x = target + (d + j) * k;
        v = (v - omega * j) * k;
    }
}
