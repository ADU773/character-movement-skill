using UnityEngine;

/// Overlapping action: the bone trails its animated direction and settles. Add one per chain bone, parents first.
[DefaultExecutionOrder(100)] // after PoseLayer
public class LagBone : MonoBehaviour
{
    public Vector3 localTip = new Vector3(0, 0.2f, 0);
    public float omega = 18f; // about 25 near the body, 10 at the tip
    public float maxAngle = 35f;
    Vector3 tip, velocity;

    void OnEnable() { tip = transform.TransformPoint(localTip); velocity = Vector3.zero; }

    void LateUpdate()
    {
        Vector3 target = transform.TransformPoint(localTip);
        if ((target - tip).sqrMagnitude > 1) OnEnable(); // teleport
        float dt = Time.deltaTime, k = Mathf.Exp(-omega * dt);
        Vector3 d = tip - target, j = (velocity + omega * d) * dt;
        tip = target + (d + j) * k;
        velocity = (velocity - omega * j) * k;
        Quaternion swing = Quaternion.FromToRotation(target - transform.position, tip - transform.position);
        transform.rotation = Quaternion.RotateTowards(Quaternion.identity, swing, maxAngle) * transform.rotation;
    }
}
