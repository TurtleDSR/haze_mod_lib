## Definition Convention
It is standard convention for launchers to define a few macros via the library api.
* GAME - name of the game being launched (ex: "It Takes Two").
* LAUNCHER - name of the launcher being used (ex: "ITT Launcher").
* name of the game (ex: IT_TAKES_TWO).

* The library itself also defines each mods id, replacing . with _ and put in all caps (ex: COM_HAZELIGHTMODDING_HAZELIB).
This only applies for hazemod formatted mods.

## Instructions: (parameters are case sensitive)
* @define \<name> \<value> - Defines a macro to text, if no value is provided, value will be set to "".

* @{\<macro>} - Inline macro replacement; replaces the text here with whatever value macro holds.

* @ifdef \<macro> - If macro is defined the code in that branch will be processed.

* @ifndef \<macro> - If macro is not defined the code in that branch will be processed.

* @elifdef \<macro>, @elifndef \<macro>, @else, @endif - Conditional control instructions, should be evident by 
their names what they do.

* @open \<file> - Opens a file, all operations will be done in this file until a new one is opened.

* @import \<file> - Adds an import of the spcified file to the currently opened file.

* @patch \<class> \<type> \<target> - Replaces a target function, enum or property within the specified class found within the currently opened file. type can be either property, enum, or function. @end must be used to define where the patch code scope ends. Class can be either a specified class/struct or auto (finds first instance of the target identifier).
  
* @prepatch \<class> \<target> - Injects code to be ran BEFORE the execution of a target function. Class can be either a specified class/struct or auto (finds first instance under of target function name).

* @postpatch \<class> \<target> - Injects code to be ran AFTER the execution of a target function. Has greater performance and injection speed impact than prepatch, so only use this when order matters. Class can be either a specified class/struct or auto (finds first instance under of target function name).

* @add \<class> \<type> - Adds a target function, enum, or property within the specified class found within the currently opened file. type can be either property, enum, or function. @end must be used to define where the added code scope ends. Class can be either a class/struct (not generally good practice to add functions to structs and adding a UFUNCTION will result in error) or auto (will add to the first found class) or global (added to the global scope).

* @end - Closes the scope of the current @patch or @add operation.

## Examples:
* ### @open: 
  ```cpp
  @open Rice/Debug/DebugInfoWidget.as
  ```
* ### @patch:
  * #### function:
    ```cpp
    @open Rice/Debug/DebugInfoWidget.as
    @patch auto function UpdateText //patch first UpdateText function found in file
      void UpdateText() //makes the current loaded progress point appear in the bottom right corner
      {
        FString Text;
        Text += Progress::DebugGetActiveProgressPoint();

        Text += "\n"; 
        TextWidget.SetText(FText::FromString(Text));
      }
    @end
    ```
  * #### property:
    ```cpp
    @open Cake/LevelSpecific/Shed/Vacuum/VacuumBoss/VacuumBoss.as
    @patch AVacuumBoss property SlamAmount //patch property in class AVacuumBoss
      int SlamAmount = 12; //double slam amount to 12
    @end
    ```
  * #### enum:
    ```cpp
    @open Cake/LevelSpecific/Shed/Vacuum/VacuumBoss/VacuumBoss.as
    @patch global enum EVacuumBossAttackMode //patch enum found globally in VacuumBoss.as
      enum EVacuumBossAttackMode
      {
        Debris,
        Slam,
      	DoubleSlam,
        DebrisSlam,
        Minefield,
        Bombs,
        ModdedFinalPhase, //add new phase to boss
      }
    @end
    ```
* ### @add:
  * #### function:
    ```cpp
    @open Vino/Character/PlayerCharacter.as
    @add auto function //speedtools show volumes dev menu button, auto adds it to the first class in file
      UFUNCTION(DevFunction)
      void Show_Volumes()
      {
        System::ExecuteConsoleCommand("show volumes");
      }
    @end
    ```
  * #### property:
    ```cpp
    @add auto property
      UPROPERTY(CustomMod)
      int custom_value = 3;
    @end
    ```
* ### @prepatch:
  ```cpp
  @prepatch auto Tick //patch PlayerCharacter Tick function to bind a modded subsystem to the games ticks
    if(Lobby::GetLobby().Network == EHazeLobbyNetwork::Local) {
      if(IsCody()) GetPreloader().Tick(DeltaTime);
    } else {
      if(HasControl()) GetPreloader().Tick(DeltaTime);
    }
  @end
  ```
* ### @postpatch:
  ```cpp
  @postpatch auto BeginPlay //patch actor BeginPlay to update its position
    self.ActorLocation += FVector(10, 10, 0);
  ```

* ### @import:
  ```cpp
  @import Mods.MyMod.FunctionLibrary.as //imports a library to the currently opened file to use in a patched function.
  ```

* ## @define:
```cpp
@define ITER 100

for(int i = 0; i < @{ITER}; i++) {
  //something to do
}
```

* ## @ifdef:
```cpp
@ifdef IT_TAKES_TWO
  // It takes two hooking code
@elifdef SPLIT_FICTION
  // Split fiction hooking code 
@else
  // generic fallback hook
@endif
```