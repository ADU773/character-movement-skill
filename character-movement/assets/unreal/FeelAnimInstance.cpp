#include "FeelAnimInstance.h"

#include "Components/SkeletalMeshComponent.h"
#include "FeelCharacter.h"

namespace
{
	constexpr float DipOmega = 12.f;
	constexpr float LeanOmega = 10.f;

	// Critically damped and exact for any frame time.
	template <typename T>
	void Spring(T& X, T& V, const T& Target, float Omega, float Dt)
	{
		const T D = X - Target;
		const T J = (V + D * Omega) * Dt;
		const float K = FMath::Exp(-Omega * Dt);
		X = Target + (D + J) * K;
		V = (V - J * Omega) * K;
	}
}

void UFeelAnimInstance::NativeInitializeAnimation()
{
	Super::NativeInitializeAnimation();
	Character = Cast<AFeelCharacter>(TryGetPawnOwner()); // null in the animation editor preview
	if (Character.IsValid())
	{
		Character->OnPelvisKick.Remove(KickHandle); // this can run more than once
		KickHandle = Character->OnPelvisKick.AddWeakLambda(this, [this](float Amount)
		{
			DipVelocity = -Amount * DipOmega * FMath::Exp(1.f); // the spring then bottoms out at exactly Amount
		});
		ResetPose();
	}
}

void UFeelAnimInstance::NativeUninitializeAnimation()
{
	if (Character.IsValid())
	{
		Character->OnPelvisKick.Remove(KickHandle);
	}
	Super::NativeUninitializeAnimation();
}

void UFeelAnimInstance::ResetPose()
{
	Dip = DipVelocity = 0.f;
	Lean = LeanVelocity = FVector::ZeroVector;
	LastVelocity = Character.IsValid() ? Character->GetVelocity() * FVector(1.f, 1.f, 0.f) : FVector::ZeroVector;
}

void UFeelAnimInstance::NativeUpdateAnimation(float DeltaSeconds)
{
	Super::NativeUpdateAnimation(DeltaSeconds);
	if (!Character.IsValid() || DeltaSeconds <= 0.f)
	{
		return;
	}
	const FVector Full = Character->GetVelocity();
	const FVector Flat(Full.X, Full.Y, 0.f);
	GroundSpeed = Flat.Size();
	VerticalSpeed = Full.Z;
	bInAir = Character->GetCharacterMovement()->IsFalling();
	MoveAngle = GroundSpeed > 1.f ? FRotator::NormalizeAxis(Flat.Rotation().Yaw - Character->GetActorRotation().Yaw) : 0.f;

	Spring(Dip, DipVelocity, 0.f, DipOmega, DeltaSeconds);
	PelvisOffset = FVector(0.f, 0.f, Dip);

	const FVector Goal = ((Flat - LastVelocity) / DeltaSeconds / 980.f * 0.5f).GetClampedToMaxSize(FMath::Tan(FMath::DegreesToRadians(MaxLean)));
	LastVelocity = Flat;
	Spring(Lean, LeanVelocity, bInAir ? FVector::ZeroVector : Goal, LeanOmega, DeltaSeconds);
	const FVector Local = GetOwningComponent()->GetComponentTransform().InverseTransformVectorNoScale(Lean);
	const FVector Axis = FVector::CrossProduct(FVector::UpVector, Local).GetSafeNormal(); // tilts up towards the acceleration
	HalfLean = Axis.IsZero() ? FRotator::ZeroRotator : FQuat(Axis, FMath::Atan(Lean.Size()) * 0.5f).Rotator();

	// "Phase" is a 0 to 1 float curve on the locomotion clips. Without it this stays at zero.
	const float Amount = PelvisYawAmount * FMath::Clamp(GroundSpeed / Character->GetCharacterMovement()->MaxWalkSpeed, 0.f, 1.f);
	const float Yaw = bInAir ? 0.f : Amount * FMath::Sin(2.f * PI * GetCurveValue(TEXT("Phase")));
	PelvisYaw = FRotator(0.f, Yaw, 0.f);
	SpineYaw = FRotator(0.f, -2.f * Yaw, 0.f);
}
