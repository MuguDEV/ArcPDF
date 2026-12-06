package com.arcpdf.app

import android.app.Activity
import android.appwidget.AppWidgetManager
import android.content.Intent
import android.os.Bundle
import android.view.ViewGroup
import android.widget.ArrayAdapter
import android.widget.LinearLayout
import android.widget.ListView
import android.widget.SearchView
import android.widget.TextView
import java.io.File

class PinnedPdfConfigurationActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val id = intent.getIntExtra(
            AppWidgetManager.EXTRA_APPWIDGET_ID,
            AppWidgetManager.INVALID_APPWIDGET_ID,
        )
        val result = Intent().putExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, id)
        setResult(RESULT_CANCELED, result)
        if (!PdfWidgets.isPinnedWidget(this, id)) {
            finish()
            return
        }

        val layout = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            val padding = (16 * resources.displayMetrics.density).toInt()
            setPadding(padding, padding, padding, padding)
        }
        layout.addView(TextView(this).apply {
            setText(R.string.widget_choose_pdf)
            textSize = 22f
        })
        val search = SearchView(this).apply {
            queryHint = getString(R.string.widget_search_pdf)
            isIconifiedByDefault = false
            isFocusable = false
        }
        layout.addView(search)
        val empty = TextView(this)
        val list = ListView(this)
        val listContainer = android.widget.FrameLayout(this).apply {
            addView(list, ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT)
            addView(empty)
        }
        layout.addView(listContainer, LinearLayout.LayoutParams(
            ViewGroup.LayoutParams.MATCH_PARENT, 0, 1f,
        ))
        list.emptyView = empty
        val adapter = ArrayAdapter<String>(this, android.R.layout.simple_list_item_1)
        list.adapter = adapter
        setContentView(layout)

        Thread {
            val files = PdfWidgets.readLibrary(applicationContext)
            runOnUiThread {
                if (isDestroyed || isFinishing) return@runOnUiThread
                var visible = emptyList<File>()
                fun show(query: String) {
                    visible = files.filter { it.path.contains(query.trim(), ignoreCase = true) }
                    adapter.clear()
                    adapter.addAll(visible.map { file -> "${file.name}\n${file.parent.orEmpty()}" })
                    empty.setText(
                        if (files.isEmpty()) R.string.widget_library_empty else R.string.widget_no_matches,
                    )
                }
                show(search.query.toString())
                search.setOnQueryTextListener(object : SearchView.OnQueryTextListener {
                    override fun onQueryTextSubmit(query: String): Boolean = true
                    override fun onQueryTextChange(query: String): Boolean {
                        show(query)
                        return true
                    }
                })
                list.setOnItemClickListener { _, _, position, _ ->
                    val path = visible.getOrNull(position)?.path ?: return@setOnItemClickListener
                    if (PdfWidgets.pin(this, id, path)) {
                        setResult(RESULT_OK, result)
                        finish()
                    } else {
                        android.widget.Toast.makeText(
                            this, R.string.widget_pdf_unavailable, android.widget.Toast.LENGTH_SHORT,
                        ).show()
                    }
                }
            }
        }.start()
    }
}
