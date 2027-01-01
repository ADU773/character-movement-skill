#include "FeelCharacter.h"

#include "Animation/AnimMontage.h"
#include "Components/SkeletalMeshComponent.h"
#include "Engine/World.h"
#include "MotionWarpingComponent.h"
#include "PhysicsEngine/PhysicalAnimationComponent.h"

UFeelMovementComponent::UFeelMovementComponent()
{
	bWantsInitializeComponent = true;
	GravityScale = 1.f;
	MaxWalkSpeed = 550.f;
	MaxAcceleration = MaxWalkSpeed / 0.15f; // top speed in 0.15 s
	BrakingDecelerationWalking = MaxWalkSpeed / 0.1f; // stop in 0.1 s
	bUseSeparateBrakingFriction = true; // otherwise friction is added on top of the value above
	BrakingFriction = 0.f;
	AirControl = 0.4f;
	bMaintainHorizontalGroundVelocity = false; // surface normal: same speed up and down slopes
	SetWalkableFloorAngle(48.f);
}

void UFeelMovementComponent::InitializeComponent()
{
	Super::InitializeComponent();
	const float G = 2.f * JumpHeight / FMath::Square(TimeToApex);
	JumpZVelocity = FMath::Sqrt(2.f * G * JumpHeight - FMath::Square(HangSpeed) * (1.f / HangScale - 1.f));
}

float UFeelMovementComponent::GetGravityZ() const
{
	if (!IsFalling())
	{
		return Super::GetGravityZ();
	}
	const float G = 2.f * JumpHeight / FMath::Square(TimeToApex);
	const float Vz = Velocity.Z;
	float Scale = 1.f;
	if (Vz > HangSpeed && !bJumpHeld)
	{
		Scale = CutScale;
	}
	else if (FMath::Abs(Vz) <= HangSpeed)
	{
		Scale = HangScale;
	}
	else if (Vz < 0.f)
	{
		Scale = FallScale;
	}
	return -G * Scale * GravityScale;
}

AFeelCharacter::AFeelCharacter(const FObjectInitializer& ObjectInitializer)
	: Super(ObjectInitializer.SetDefaultSubobjectClass<UFeelMovementComponent>(ACharacter::CharacterMovementComponentName))
{
	PrimaryActorTick.bCanEverTick = true;
	MotionWarping = CreateDefaultSubobject<UMotionWarpingComponent>(TEXT("MotionWarping"));
	PhysicalAnimation = CreateDefaultSubobject<UPhysicalAnimationComponent>(TEXT("PhysicalAnimation"));
}

UFeelMovementComponent* AFeelCharacter::Feel() const
{
	return CastChecked<UFeelMovementComponent>(GetCharacterMovement());
}

void AFeelCharacter::BeginPlay()
{
	Super::BeginPlay();
	PhysicalAnimation->SetSkeletalMeshComponent(GetMesh());
}

void AFeelCharacter::PressJump()
{
	BufferUntil = GetWorld()->GetTimeSeconds() + BufferTime;
	Feel()->bJumpHeld = true;
	Jump();
}

void AFeelCharacter::ReleaseJump()
{
	Feel()->bJumpHeld = false;
	StopJumping();
}

bool AFeelCharacter::CanJumpInternal_Implementation() const
{
	// Do not test JumpCurrentCount here: the engine raises it before this call when already falling.
	return Super::CanJumpInternal_Implementation() || GetWorld()->GetTimeSeconds() < CoyoteUntil;
}

void AFeelCharacter::OnJumped_Implementation()
{
	Super::OnJumped_Implementation();
	CoyoteUntil = 0.0;
	BufferUntil = 0.0;
	OnPelvisKick.Broadcast(TakeoffDip); // anticipation on the pose, the capsule has already left
}

void AFeelCharacter::OnWalkingOffLedge_Implementation(const FVector& PreviousFloorImpactNormal, const FVector& PreviousFloorContactNormal, const FVector& PreviousLocation, float TimeDelta)
{
	Super::OnWalkingOffLedge_Implementation(PreviousFloorImpactNormal, PreviousFloorContactNormal, PreviousLocation, TimeDelta);
	CoyoteUntil = GetWorld()->GetTimeSeconds() + CoyoteTime;
	Feel()->bJumpHeld = true; // no jump to cut short
}

void AFeelCharacter::Landed(const FHitResult& Hit)
{
	const float Impact = -GetCharacterMovement()->Velocity.Z;
	Super::Landed(Hit);
	OnPelvisKick.Broadcast(FMath::Clamp((Impact - 200.f) / 1000.f, 0.f, 1.f) * MaxLandingDip);
	if (GetWorld()->GetTimeSeconds() < BufferUntil)
	{
		Jump();
	}
}

bool AFeelCharacter::TryWarpedAction(UAnimMontage* Montage, const FVector& ClipTravel, const FVector& Target, const FRotator& Facing, float MaxStretch)
{
	const FVector Feet = GetActorLocation() - FVector(0.f, 0.f, GetSimpleCollisionHalfHeight());
	const FVector Travel = GetActorQuat().RotateVector(ClipTravel);
	if (!Montage || ((Target - Feet) - Travel).Size() > Travel.Size() * MaxStretch)
	{
		return false;
	}
	MotionWarping->AddOrUpdateWarpTargetFromLocationAndRotation(WarpTargetName, Target, Facing);
	return PlayAnimMontage(Montage) > 0.f;
}

void AFeelCharacter::HitReact(FName Bone, const FVector& Impulse, float Strength)
{
	FPhysicalAnimationData Drive;
	Drive.bIsLocalSimulation = false; // world space, so position strength holds the body up against gravity
	Drive.OrientationStrength = 1000.f;
	Drive.AngularVelocityStrength = 100.f;
	Drive.PositionStrength = 1000.f;
	Drive.VelocityStrength = 100.f;
	PhysicalAnimation->ApplyPhysicalAnimationSettingsBelow(Bone, Drive, true);
	PhysicalAnimation->SetStrengthMultiplyer(Strength);
	GetMesh()->SetAllBodiesBelowSimulatePhysics(Bone, true, true);
	GetMesh()->AddImpulse(Impulse, Bone);
	LooseBone = Bone;
	LooseStrength = Strength;
}

void AFeelCharacter::Tick(float DeltaSeconds)
{
	Super::Tick(DeltaSeconds);
	if (LooseBone.IsNone())
	{
		return;
	}
	LooseStrength = FMath::Min(1.f, LooseStrength + DeltaSeconds / HitRecoveryTime);
	PhysicalAnimation->SetStrengthMultiplyer(LooseStrength);
	// Hand the pose back to the animation over the second half of the recovery.
	GetMesh()->SetAllBodiesBelowPhysicsBlendWeight(LooseBone, FMath::Clamp(2.f * (1.f - LooseStrength), 0.f, 1.f));
	if (LooseStrength >= 1.f)
	{
		GetMesh()->SetAllBodiesBelowSimulatePhysics(LooseBone, false, true);
		LooseBone = NAME_None;
	}
}
