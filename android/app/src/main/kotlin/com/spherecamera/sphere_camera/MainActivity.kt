package com.spherecamera.sphere_camera

import android.content.Context
import android.hardware.Sensor
import android.hardware.SensorEvent
import android.hardware.SensorEventListener
import android.hardware.SensorManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel

class MainActivity : FlutterActivity() {
    companion object {
        private const val ROTATION_CHANNEL = "com.spherecamera/rotation_vector"
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        EventChannel(flutterEngine.dartExecutor.binaryMessenger, ROTATION_CHANNEL)
            .setStreamHandler(object : EventChannel.StreamHandler, SensorEventListener {
                private var sensorManager: SensorManager? = null
                private var eventSink: EventChannel.EventSink? = null
                private val quat = FloatArray(4)

                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    eventSink = events
                    val sm = getSystemService(Context.SENSOR_SERVICE) as SensorManager
                    sensorManager = sm
                    val sensor = sm.getDefaultSensor(Sensor.TYPE_GAME_ROTATION_VECTOR)
                        ?: sm.getDefaultSensor(Sensor.TYPE_ROTATION_VECTOR)
                    if (sensor != null) {
                        sm.registerListener(this, sensor, SensorManager.SENSOR_DELAY_GAME)
                    } else {
                        events?.error("NO_SENSOR", "Rotation vector sensor unavailable", null)
                    }
                }

                override fun onCancel(arguments: Any?) {
                    sensorManager?.unregisterListener(this)
                    sensorManager = null
                    eventSink = null
                }

                override fun onSensorChanged(event: SensorEvent) {
                    // getQuaternionFromVector returns [w, x, y, z]
                    SensorManager.getQuaternionFromVector(quat, event.values)
                    eventSink?.success(
                        doubleArrayOf(
                            quat[1].toDouble(), // x
                            quat[2].toDouble(), // y
                            quat[3].toDouble(), // z
                            quat[0].toDouble(), // w
                        )
                    )
                }

                override fun onAccuracyChanged(sensor: Sensor?, accuracy: Int) {}
            })
    }
}
