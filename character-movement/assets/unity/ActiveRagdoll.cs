using UnityEngine;

/// Put this on a separate physics copy of the skeleton: Rigidbodies joined by ConfigurableJoints, root first.
/// `animated` holds the matching bones of the skeleton the Animator drives, in the same order.
/// Render the physics copy while active and the animated one otherwise.
public class ActiveRagdoll : MonoBehaviour
{
    public Rigidbody[] bodies;
    public Transform[] animated;
    public float stiffness = 18f; // spring per unit of inertia is stiffness squared
    public float recoveryTime = 0.5f;

    ConfigurableJoint[] joints;
    Quaternion[] startLocal;
    Vector3[] lastTarget;
    float strength = 1f;

    void Awake()
    {
        int n = bodies.Length;
        joints = new ConfigurableJoint[n];
        startLocal = new Quaternion[n];
        lastTarget = new Vector3[n];
        for (int i = 0; i < n; i++)
        {
            joints[i] = bodies[i].GetComponent<ConfigurableJoint>(); // null on the root
            startLocal[i] = bodies[i].transform.localRotation;
            lastTarget[i] = animated[i].position;
            if (!joints[i]) continue;
            joints[i].rotationDriveMode = RotationDriveMode.Slerp;
            joints[i].xMotion = joints[i].yMotion = joints[i].zMotion = ConfigurableJointMotion.Locked;
        }
    }

    /// strengthLeft 0 is limp, 1 is fully driven.
    public void Hit(Rigidbody struck, Vector3 impulse, Vector3 point, float strengthLeft = 0.2f)
    {
        strength = strengthLeft;
        struck.AddForceAtPosition(impulse, point, ForceMode.Impulse);
    }

    void FixedUpdate()
    {
        float dt = Time.fixedDeltaTime;
        strength = Mathf.Min(1, strength + dt / recoveryTime);
        float omega = Mathf.Min(stiffness, 0.5f / dt) * strength;
        for (int i = 0; i < bodies.Length; i++)
        {
            Vector3 target = animated[i].position, targetVelocity = (target - lastTarget[i]) / dt;
            lastTarget[i] = target;
            Rigidbody body = bodies[i];
#if UNITY_6000_0_OR_NEWER
            Vector3 current = body.linearVelocity;
#else
            Vector3 current = body.velocity;
#endif
            // Position pull as well: joint rotation alone cannot hold the body up against gravity.
            Vector3 pull = (target - body.position) * (omega * omega) + (targetVelocity - current) * (2 * omega);
            body.AddForce(pull, ForceMode.Acceleration);
            if (!joints[i]) continue;
            SetTarget(joints[i], animated[i].localRotation, startLocal[i]);
            float inertia = Mathf.Max(body.inertiaTensor.x, body.inertiaTensor.y, body.inertiaTensor.z);
            JointDrive drive = joints[i].slerpDrive;
            drive.positionSpring = inertia * omega * omega;
            drive.positionDamper = inertia * 2 * omega;
            drive.maximumForce = float.MaxValue;
            joints[i].slerpDrive = drive;
        }
    }

    // targetRotation is measured in the joint's own axes, from its starting pose, and inverted.
    static void SetTarget(ConfigurableJoint joint, Quaternion local, Quaternion start)
    {
        Vector3 right = joint.axis, forward = Vector3.Cross(joint.axis, joint.secondaryAxis).normalized;
        Vector3 up = Vector3.Cross(forward, right).normalized;
        Quaternion space = Quaternion.LookRotation(forward, up);
        joint.targetRotation = Quaternion.Inverse(space) * Quaternion.Inverse(local) * start * space;
    }
}
