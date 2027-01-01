#pragma once

#include "CoreMinimal.h"
#include "GameFramework/Character.h"
#include "GameFramework/CharacterMovementComponent.h"
#include "FeelCharacter.generated.h"

class UMotionWarpingComponent;
class UPhysicalAnimationComponent;
class UAnimMontage;

DECLARE_MULTICAST_DELEGATE_OneParam(FOnPelvisKick, float /* dip in cm */);

/** Hang time, short hops and fast falls through gravity. Distances in cm. */
UCLASS()
class UFeelMovementComponent : public UCharacterMovementComponent
{
	GENERATED_BODY()

public:
	UFeelMovementComponent();
	virtual void InitializeComponent() override;
	virtual float GetGravityZ() const override;

	UPROPERTY(EditAnywhere, Category = "Feel") float JumpHeight = 120.f;
	UPROPERTY(EditAnywhere, Category = "Feel") float TimeToApex = 0.35f;
	UPROPERTY(EditAnywhere, Category = "Feel") float HangSpeed = 100.f;
	UPROPERTY(EditAnywhere, Category = "Feel") float HangScale = 0.5f;
	UPROPERTY(EditAnywhere, Category = "Feel") float FallScale = 1.8f;
	UPROPERTY(EditAnywhere, Category = "Feel") float CutScale = 2.5f;

	/** True while the button is down, and also when falling without having jumped. */
	bool bJumpHeld = true;
};

UCLASS()
class AFeelCharacter : public ACharacter
{
	GENERATED_BODY()

public:
	AFeelCharacter(const FObjectInitializer& ObjectInitializer);

	/** Bind these two to the jump input's Started and Completed events. */
	void PressJump();
	void ReleaseJump();

	/** Motion warping. ClipTravel is the montage's root movement in local space. Returns false if it would stretch too far. */
	bool TryWarpedAction(UAnimMontage* Montage, const FVector& ClipTravel, const FVector& Target, const FRotator& Facing, float MaxStretch = 0.3f);

	/** Active ragdoll: bodies below Bone go loose, then recover. Needs a Physics Asset and an authored profile. */
	void HitReact(FName Bone, const FVector& Impulse, float Strength = 0.2f);

	virtual void Tick(float DeltaSeconds) override;

	UPROPERTY(EditAnywhere, Category = "Feel") float CoyoteTime = 0.1f;
	UPROPERTY(EditAnywhere, Category = "Feel") float BufferTime = 0.1f;
	UPROPERTY(EditAnywhere, Category = "Feel") float MaxLandingDip = 30.f;
	UPROPERTY(EditAnywhere, Category = "Feel") float TakeoffDip = 8.f;
	UPROPERTY(EditAnywhere, Category = "Feel") float HitRecoveryTime = 0.5f;

	/** The name given to the Motion Warping notify state in the montage. */
	UPROPERTY(EditAnywhere, Category = "Feel") FName WarpTargetName = TEXT("Target");

	FOnPelvisKick OnPelvisKick;

protected:
	virtual void BeginPlay() override;
	virtual bool CanJumpInternal_Implementation() const override;
	virtual void OnJumped_Implementation() override;
	virtual void OnWalkingOffLedge_Implementation(const FVector& PreviousFloorImpactNormal, const FVector& PreviousFloorContactNormal, const FVector& PreviousLocation, float TimeDelta) override;
	virtual void Landed(const FHitResult& Hit) override;

private:
	UFeelMovementComponent* Feel() const;

	UPROPERTY(VisibleAnywhere, Category = "Feel") TObjectPtr<UMotionWarpingComponent> MotionWarping;
	UPROPERTY(VisibleAnywhere, Category = "Feel") TObjectPtr<UPhysicalAnimationComponent> PhysicalAnimation;

	double CoyoteUntil = 0.0;
	double BufferUntil = 0.0;
	FName LooseBone = NAME_None;
	float LooseStrength = 1.f;
};
