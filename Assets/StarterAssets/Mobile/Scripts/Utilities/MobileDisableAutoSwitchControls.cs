/*
The PlayerInput component has an auto-switch control scheme action that allows automatic changing of connected devices.
IE: Switching from Keyboard to Gamepad in-game.
When built to a mobile phone; in most cases, there is no concept of switching connected devices as controls are typically driven through what is on the device's hardware (Screen, Tilt, etc)
In Input System 1.0.2, if the PlayerInput component has Auto Switch enabled, it will search the mobile device for connected devices; which is very costly and results in bad performance.
This is fixed in Input System 1.1.
For the time-being; this script will disable a PlayerInput's auto switch control schemes; when project is built to mobile.
*/

using Com.GCTC.ZombCube;
using Photon.Pun;
using UnityEngine;
using UnityEngine.InputSystem;

public class MobileDisableAutoSwitchControls : MonoBehaviourPun
{

#if (UNITY_IOS || UNITY_ANDROID)

    [Header("Target")]
    public PlayerInput playerInput;

    private GameObject currentPlayer, touchZone, lookStick;

    public void GetPlayer(GameObject player)
    {
        currentPlayer = player;
        playerInput = currentPlayer.GetComponent<PlayerInput>();
    }

    void Start()
    {
        ApplyLookMode();
        HandleMobileControls();
    }

    private void OnEnable()
    {
        // Resume / pause turn the controls back on; the setting may have changed in the pause menu.
        ApplyLookMode();
    }

    // The swipe area and the look stick are children of these controls. Found even while hidden
    // (GameObject.Find only sees active objects).
    private void FindLookControls()
    {
        if (touchZone != null && lookStick != null) return;
        foreach (Transform t in GetComponentsInChildren<Transform>(true))
        {
            if (touchZone == null && t.name == "UI_Virtual_TouchZone") touchZone = t.gameObject;
            else if (lookStick == null && t.name == "UI_Virtual_Joystick_Look") lookStick = t.gameObject;
        }
        if (touchZone == null) touchZone = GameObject.Find("UI_Virtual_TouchZone");
        if (lookStick == null) lookStick = GameObject.Find("UI_Virtual_Joystick_Look");
    }

    /// <summary>
    /// Swipe to Look on: the swipe area is shown and the look stick hidden. Off: the look stick is shown and the swipe
    /// area hidden (it covers the screen and would take the stick's touches). Call after turning controls back on.
    /// </summary>
    public void ApplyLookMode()
    {
        FindLookControls();
        bool swipe = PlayerPrefs.GetInt("SwipeToLook", 0) == 1;
        if (touchZone != null && touchZone.activeSelf != swipe) touchZone.SetActive(swipe);
        if (lookStick != null && lookStick.activeSelf == swipe) lookStick.SetActive(!swipe);
    }

    private void Update()
    {
        //SetSwipeOrStickLook();
        //HandleMobileControls();
    }

    public void SetSwipeOrStickLook()
    {
        ApplyLookMode();
    }

    public void EnableSwipe()
    {
        FindLookControls();
        if (touchZone != null) touchZone.SetActive(true);
        if (lookStick != null) lookStick.SetActive(false);
    }

    public void EnableStickLook()
    {
        FindLookControls();
        if (touchZone != null) touchZone.SetActive(false);
        if (lookStick != null) lookStick.SetActive(true);
    }

    void HandleMobileControls()
    {
        if (playerInput != null)
        {
            if (playerInput.currentControlScheme != "Touch")
                this.gameObject.SetActive(false);
            if (playerInput.currentControlScheme == "Touch")
                this.gameObject.SetActive(true);
        }
        
        

    }

#else

    private void Start()
    {
        if (GameScenes.IsPartyActive)
        {
            gameObject.SetActive(false);
            //Destroy(this.gameObject);
        }
        else
            Destroy(this.gameObject);
    }

    public void SetSwipeOrStickLook()
    {
        
    }

    public void ApplyLookMode()
    {
    }


#endif

}
