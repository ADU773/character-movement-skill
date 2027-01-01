#pragma once

#include "CoreMinimal.h"
#include "Animation/AnimInstance.h"
#include "FeelAnimInstance.generated.h"

class AFeelCharacter;

/** Values for the Anim Graph. All rotations are in component space. */
UCLASS()
class UFeelAnimInstance : public UAnimInstance
{
	GENERATED_BODY()

public:
	virtual void NativeInitializeAnimation() override;
	virtual void NativeUninitializeAnimation() override;
	virtual void NativeUpdateAnimation(float DeltaSeconds) override;

	/** Call after a teleport or respawn. */
	UFUNCTION(BlueprintCallable, Category = "Feel") void ResetPose();

	UPROPERTY(EditAnywhere, Category = "Feel") float MaxLean = 14.f;
	UPROPERTY(EditAnywhere, Category = "Feel") float PelvisYawAmount = 8.f;

	/** Blend space input, and the Locomotion Speed pin of Stride Warping. */
	UPROPERTY(BlueprintReadOnly, Category = "Feel") float GroundSpeed = 0.f;
	UPROPERTY(BlueprintReadOnly, Category = "Feel") float VerticalSpeed = 0.f;
	UPROPERTY(BlueprintReadOnly, Category = "Feel") bool bInAir = false;
	/** -180 to 180, for Orientation Warping and strafe blend spaces. */
	UPROPERTY(BlueprintReadOnly, Category = "Feel") float MoveAngle = 0.f;
	/** Add to the pelvis translation. */
	UPROPERTY(BlueprintReadOnly, Category = "Feel") FVector PelvisOffset = FVector::ZeroVector;
	/** Half on the pelvis, half shared by the spine bones. */
	UPROPERTY(BlueprintReadOnly, Category = "Feel") FRotator HalfLean = FRotator::ZeroRotator;
	UPROPERTY(BlueprintReadOnly, Category = "Feel") FRotator PelvisYaw = FRotator::ZeroRotator;
	/** Total for the spine: divide by the number of spine bones. */
	UPROPERTY(BlueprintReadOnly, Category = "Feel") FRotator SpineYaw = FRotator::ZeroRotator;

private:
	TWeakObjectPtr<AFeelCharacter> Character;
	FDelegateHandle KickHandle;
	float Dip = 0.f;
	float DipVelocity = 0.f;
	FVector Lean = FVector::ZeroVector;
	FVector LeanVelocity = FVector::ZeroVector;
	FVector LastVelocity = FVector::ZeroVector;
};
